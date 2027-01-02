// ============================================================================
// 파일명: LoggingTests.swift
// 설명: 진단 로그 수준, 마스킹 및 감사 로그 분리 동작을 검증합니다.
// 변경이력:
// 1. 2027-01-02 12:42, Copilot, 중앙 로깅 및 감사 기록 회귀 테스트 추가
// ============================================================================

import Foundation
import SwiftData
import Testing
@testable import KiwoomDayTrader

private final class DiagnosticSinkSpy: DiagnosticLogSink, @unchecked Sendable {
    struct Event {
        let level: DiagnosticLogLevel
        let category: ApplicationLogCategory
        let message: String
    }

    private let lock = NSLock()
    private var storedEvents: [Event] = []

    var events: [Event] {
        lock.lock()
        defer { lock.unlock() }
        return storedEvents
    }

    func write(level: DiagnosticLogLevel, category: ApplicationLogCategory, message: String) {
        lock.lock()
        defer { lock.unlock() }
        storedEvents.append(Event(level: level, category: category, message: message))
    }
}

private actor AuditWriterSpy {
    private(set) var items: [PendingAuditLog] = []
    let succeeds: Bool

    init(succeeds: Bool = true) {
        self.succeeds = succeeds
    }

    func write(_ item: PendingAuditLog) -> Bool {
        items.append(item)
        return succeeds
    }
}

private actor AuditWriterGate {
    private(set) var started = false
    private var released = false
    private var continuation: CheckedContinuation<Void, Never>?

    func write(_ item: PendingAuditLog) async -> Bool {
        started = true
        if !released {
            await withCheckedContinuation { continuation = $0 }
        }
        return true
    }

    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}

@MainActor private final class SelectedLevelBox {
    var value: DiagnosticLogLevel = .critical
}

struct LoggingTests {
    @Test func legacySettingsDefaultToCriticalAndRoundTripSelectedLevel() throws {
        let encoded = try JSONEncoder().encode(SystemRuntimeSettings.default)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "diagnosticLogLevel")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        #expect(try JSONDecoder().decode(SystemRuntimeSettings.self, from: legacy).diagnosticLogLevel == .critical)

        var settings = SystemRuntimeSettings.default
        settings.diagnosticLogLevel = .debug
        let restored = try JSONDecoder().decode(SystemRuntimeSettings.self, from: JSONEncoder().encode(settings))
        #expect(restored.diagnosticLogLevel == .debug)
    }

    @Test func masksKnownSensitiveFieldsAndSystemAmounts() {
        let input = #"Authorization: Bearer abc.xyz | Authorization: Basic Zm9vOmJhcg== | https://user:pass@example.invalid/ | appkey="key 123", secretkey:sec123, 계좌번호:12345678, 주문번호:ORDER-42, 수량:10, 단가:75000"#
        let redacted = LogRedactor.redact(input)
        for secret in ["abc.xyz", "Zm9vOmJhcg", "user:pass", "key 123", "123", "sec123", "12345678", "ORDER-42"] {
            #expect(!redacted.contains(secret))
        }
        #expect(LogRedactor.redact(redacted) == redacted)
        #expect(redacted.contains("수량:10"))
        #expect(redacted.contains("단가:75000"))
        let system = LogRedactor.systemMessage(input)
        #expect(!system.contains("75000"))
        #expect(!system.contains("수량:10"))
    }

    @Test @MainActor func everyThresholdFiltersLowerSeverityLevels() {
        let levels: [DiagnosticLogLevel] = [.trace, .debug, .info, .warning, .error, .critical]
        for (index, threshold) in levels.enumerated() {
            let sink = DiagnosticSinkSpy()
            let resolver = StockNameResolver(stockInfoClient: nil, stockListClient: nil, isSimulationMode: true)
            let journal = TradingJournalAndAuditService(
                nameResolver: resolver,
                isSimulationMode: true,
                diagnosticSink: sink,
                minimumLevel: { threshold },
                restoreAuditLogs: false
            )
            for level in levels {
                journal.appendLog(level: .info, message: level.rawValue, diagnosticLevel: level)
            }
            #expect(sink.events.map(\.level) == Array(levels[index...]))
            #expect(journal.logs.count == levels.count - index)
        }
    }

    @Test @MainActor func runtimeThresholdRoutesDiagnosticsAndPreservesAudit() async throws {
        let sink = DiagnosticSinkSpy()
        let writer = AuditWriterSpy()
        let selectedLevel = SelectedLevelBox()
        let resolver = StockNameResolver(stockInfoClient: nil, stockListClient: nil, isSimulationMode: true)
        let journal = TradingJournalAndAuditService(
            nameResolver: resolver,
            isSimulationMode: true,
            diagnosticSink: sink,
            minimumLevel: { selectedLevel.value },
            restoreAuditLogs: false,
            auditWriter: { await writer.write($0) }
        )

        journal.appendLog(level: .info, message: "일반 로그")
        journal.appendLog(level: .trade, message: "주문번호:ORDER-42, 수량:10", persistToAudit: true)
        #expect(journal.logs.count == 1)
        #expect(!journal.logs[0].message.contains("ORDER-42"))
        #expect(sink.events.isEmpty)

        selectedLevel.value = .debug
        journal.appendLog(level: .signal, message: "진단", diagnosticLevel: .debug)
        #expect(journal.logs.first?.diagnosticLevel == .debug)
        #expect(journal.logs.first?.level == .signal)
        journal.recordWebSocketLifecycleLog(symbol: nil, message: "연결", isError: false)
        #expect(sink.events.map(\.level) == [.debug, .info])
        #expect(sink.events.map(\.category) == [.trading, .webSocket])

        await journal.flushAuditLogs()
        let items = await writer.items
        #expect(items.count == 1)
        #expect(items.first?.entry.message.contains("수량:10") == true)
        #expect(items.first?.entry.message.contains("ORDER-42") == false)
    }

    @Test @MainActor func auditOverflowAndFailureAreVisibleAndRecentLogsAreBounded() async throws {
        let sink = DiagnosticSinkSpy()
        let writer = AuditWriterSpy(succeeds: false)
        let resolver = StockNameResolver(stockInfoClient: nil, stockListClient: nil, isSimulationMode: true)
        let journal = TradingJournalAndAuditService(
            nameResolver: resolver,
            isSimulationMode: true,
            diagnosticSink: sink,
            minimumLevel: { .critical },
            auditQueueCapacity: 1,
            restoreAuditLogs: false,
            auditWriter: { await writer.write($0) }
        )

        journal.appendLog(level: .trade, message: "첫 주문", persistToAudit: true)
        journal.appendLog(level: .trade, message: "두 번째 주문", persistToAudit: true)
        #expect(journal.logs.contains { $0.message.contains("대기열") })
        await journal.flushAuditLogs()
        #expect(journal.logs.contains { $0.message.contains("저장에 실패") })
        #expect(sink.events.filter { $0.level == .critical }.count == 2)

        for index in 0..<510 {
            journal.appendLog(level: .info, message: "이벤트 \(index)", diagnosticLevel: .critical)
        }
        #expect(journal.logs.count == 500)
        #expect(journal.logs.first?.message == "이벤트 509")
    }

    @Test @MainActor func auditQueueDoesNotWaitForAnInFlightWrite() async throws {
        let gate = AuditWriterGate()
        let sink = DiagnosticSinkSpy()
        let resolver = StockNameResolver(stockInfoClient: nil, stockListClient: nil, isSimulationMode: true)
        let journal = TradingJournalAndAuditService(
            nameResolver: resolver,
            isSimulationMode: true,
            diagnosticSink: sink,
            minimumLevel: { .critical },
            auditQueueCapacity: 2,
            restoreAuditLogs: false,
            auditWriter: { await gate.write($0) }
        )
        journal.appendLog(level: .trade, message: "첫 주문", persistToAudit: true)
        for _ in 0..<100 {
            if await gate.started { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let started = await gate.started
        journal.appendLog(level: .trade, message: "두 번째 주문", persistToAudit: true)
        journal.appendLog(level: .trade, message: "세 번째 주문", persistToAudit: true)
        let hasOverflowWarning = journal.logs.contains { $0.message.contains("대기열") }
        await gate.release()
        await journal.flushAuditLogs()
        #expect(started)
        #expect(hasOverflowWarning)
        #expect(sink.events.contains { $0.level == .critical })
    }

    @Test @MainActor func auditIsRestoredFromAnInMemoryStoreWithoutSensitiveIdentifiers() async throws {
        let schema = Schema([TradingAuditLogEntity.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let store = TradingAuditLogStoreActor(modelContainer: container)
        let resolver = StockNameResolver(stockInfoClient: nil, stockListClient: nil, isSimulationMode: true)
        let journal = TradingJournalAndAuditService(
            nameResolver: resolver,
            isSimulationMode: true,
            minimumLevel: { .critical },
            restoreAuditLogs: false,
            auditWriter: { item in
                await store.appendAuditLog(
                    id: item.entry.id,
                    timestamp: item.entry.timestamp,
                    levelRaw: item.entry.level.rawValue + "|" + item.entry.diagnosticLevel.rawValue,
                    symbol: item.entry.symbol,
                    stockName: item.stockName,
                    message: item.entry.message,
                    isSimulation: item.isSimulation
                )
            }
        )
        journal.recordApiCallLog(
            symbol: "005930",
            message: "[REST 응답] ord_no:ORDER-42, 수량:10, 단가:75000",
            isError: false,
            persistToAudit: true
        )
        await journal.flushAuditLogs()
        let restored = await store.fetchRecentAuditLogs()
        let entry = try #require(restored.first)
        #expect(entry.level == .info)
        #expect(entry.diagnosticLevel == .info)
        #expect(entry.message.contains("수량:10"))
        #expect(entry.message.contains("단가:75000"))
        #expect(!entry.message.contains("ORDER-42"))

        let legacySaved = await store.appendAuditLog(
            id: UUID(), timestamp: .distantPast, levelRaw: "TRADE", symbol: nil,
            stockName: "-", message: "이전 감사 기록", isSimulation: true
        )
        #expect(legacySaved)
        let legacy = try #require(await store.fetchRecentAuditLogs().last)
        #expect(legacy.level == .trade)
        #expect(legacy.diagnosticLevel == .info)
    }
}
