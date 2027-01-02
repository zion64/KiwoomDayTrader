// [TradingJournalAndAuditService.swift - 블럭 1/3]
// ============================================================================
// 파일명: TradingJournalAndAuditService.swift
// 설명: 진단 로그 라우팅, 매매·체결 SwiftData 감사 기록 및 CSV 매매일지 전담 서비스
// 변경이력:
// 1. 2026-12-29 19:40, AutoTradingCoordinator에서 로깅·SwiftData 감사저장·CSV 일지 출력 책임을 독립 전담 객체로 분리
// 2. 2026-12-31 10:30, persistToAudit 파라미터 도입 — 주문요청·체결응답은 디버깅 ON/OFF 무관하게 영구 저장하고 일반/디버깅 로그는 enableDebugMode ON 시에만 UI 기록
// 3. 2026-12-31 10:45, 디버깅 스위치가 OFF 상태라도 접근토큰 발급(au10001 · /oauth2/token) 호출·응답은 항상 기본 로깅 대상으로 표시하도록 보강
// 4. 2026-12-31 11:02, REST API 로깅 시 모든 TR 코드 옆에 공식 한글명칭(예: api-id:au10001(접근토큰발급)) 자동 병기 추가
// 5. 2026-12-31 11:12, 모든 REST 호출([REST 호출])과 응답([REST 응답])은 예외 없이 디버깅 모드(enableDebugMode) ON일 때만 로깅하도록 통일
// 6. 2027-01-01 13:56, Copilot SDK (VS Code) - 토큰 폐기 API(au10002) 로그에도 공식 한글명칭 병기 추가
// 7. 2027-01-01 14:00, Copilot SDK (VS Code) - 공식 API 명세 meta.API 명칭을 로그에 동적으로 반영
// 8. 2027-01-02 12:42, Copilot, 공통 로그 수준과 카테고리, 민감정보 마스킹 및 감사 분리 적용
// ============================================================================

import Foundation
import Combine
import AppKit

nonisolated struct PendingAuditLog: Sendable {
    let entry: TradingLogEntry
    let stockName: String
    let isSimulation: Bool
}

nonisolated enum AuditLogWriter {
    static func write(_ item: PendingAuditLog) async -> Bool {
        let store = TradingAuditLogStoreActor.shared
        let saved = await store.appendAuditLog(
            id: item.entry.id,
            timestamp: item.entry.timestamp,
            levelRaw: item.entry.level.rawValue + "|" + item.entry.diagnosticLevel.rawValue,
            symbol: item.entry.symbol,
            stockName: item.stockName,
            message: item.entry.message,
            isSimulation: item.isSimulation
        )
        return saved && TradingAuditLogStoreActor.isPersistent
    }
}

/// 시스템 로그, 2계층 감사 로그 영구 저장 및 CSV 매매일지 내보내기를 전담하는 서비스 클래스
@MainActor
final class TradingJournalAndAuditService: ObservableObject {
    @Published private(set) var logs: [TradingLogEntry] = .init()
    @Published private(set) var executionRecords: [TradeExecutionRecord] = .init()
    @Published private(set) var lastExportedJournalURL: URL?
    
    private let nameResolver: StockNameResolver
    private let journalExporter: TradeJournalExporter
    private let isSimulationMode: Bool
    private let diagnosticSink: any DiagnosticLogSink
    private let minimumLevel: @MainActor () -> DiagnosticLogLevel
    private let auditWriter: @Sendable (PendingAuditLog) async -> Bool
    private let auditQueueCapacity: Int
    private var pendingAuditLogs: [PendingAuditLog] = []
    private var auditDrainTask: Task<Void, Never>?
    private var isWritingAuditLog = false
    
    /// 공식 명세 이름 캐시가 없는 초기·오프라인 상태에서 사용할 API 명칭 기본값
    private static let trKoreanNameMap: [String: String] = [
        "au10001": "접근토큰 발급",
        "au10002": "접근토큰폐기",
        "kt10000": "주식 매수주문",
        "kt10001": "주식 매도주문",
        "kt10002": "주식 정정주문",
        "kt10003": "주식 취소주문",
        "kt00004": "계좌평가현황요청",
        "ka10001": "주식기본정보요청",
        "ka10003": "체결정보요청",
        "ka10004": "주식호가요청",
        "ka10080": "주식분봉차트조회요청",
        "ka10099": "종목정보 리스트",
        "ka20001": "업종현재가요청"
    ]
    
    /// 종목명 리졸버, CSV 일지 내보내기 유틸리티 및 시뮬레이션 여부를 주입받아 초기화하는 생성자
    init(
        nameResolver: StockNameResolver,
        journalExporter: TradeJournalExporter = TradeJournalExporter(),
        isSimulationMode: Bool,
        diagnosticSink: any DiagnosticLogSink = OSLogSink(),
        minimumLevel: @escaping @MainActor () -> DiagnosticLogLevel = { SystemSettingsStore.current.diagnosticLogLevel },
        auditQueueCapacity: Int = 512,
        restoreAuditLogs: Bool = true,
        auditWriter: @escaping @Sendable (PendingAuditLog) async -> Bool = { item in
            await Task.detached(priority: .utility) {
                await AuditLogWriter.write(item)
            }.value
        }
    ) {
        self.nameResolver = nameResolver
        self.journalExporter = journalExporter
        self.isSimulationMode = isSimulationMode
        self.diagnosticSink = diagnosticSink
        self.minimumLevel = minimumLevel
        self.auditQueueCapacity = max(1, auditQueueCapacity)
        self.auditWriter = auditWriter

        guard restoreAuditLogs else { return }
        Task.detached(priority: .utility) {
            await TradingAuditLogStoreActor.shared.purgeOldLogs(olderThanDays: 30)
            let restored = await TradingAuditLogStoreActor.shared.fetchRecentAuditLogs(limit: 200)
            if !restored.isEmpty {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    let existingIDs = Set(self.logs.map(\.id))
                    let sanitized = restored.filter { !existingIDs.contains($0.id) }.map { entry in
                        TradingLogEntry(
                            id: entry.id,
                            timestamp: entry.timestamp,
                            level: entry.level,
                            diagnosticLevel: entry.diagnosticLevel,
                            symbol: entry.symbol,
                            message: LogRedactor.redact(entry.message),
                            isRestoredAuditLog: true
                        )
                    }
                    let mergedLogs = self.logs + sanitized
                    self.logs = Array(mergedLogs.sorted { $0.timestamp > $1.timestamp }.prefix(500))
                }
            }
        }
    }
    // [TradingJournalAndAuditService.swift - 블럭 2/3]
    func recordApiCallLog(symbol: String, message: String, isError: Bool, persistToAudit: Bool = false) {
        appendLog(
            level: isError ? .error : .info,
            symbol: symbol,
            message: message,
            persistToAudit: persistToAudit,
            category: .rest
        )
    }
    
    func recordWebSocketLifecycleLog(symbol: String?, message: String, isError: Bool) {
        appendLog(level: isError ? .error : .info, symbol: symbol, message: message, category: .webSocket)
    }
    
    /// 체결된 매수·매도 거래 기록을 당일 체결 이력 배열에 추가하는 메서드
    func appendExecutionRecord(_ record: TradeExecutionRecord) {
        executionRecords.append(record)
    }
    
    /// 당일 체결 내역을 CSV 파일로 내보내고 저장된 파일 경로를 갱신하는 메서드
    func exportDailyJournal(isSimulation: Bool) async {
        guard !executionRecords.isEmpty else {
            appendLog(level: .warning, message: "저장할 당일 체결 내역이 없어 CSV 생성을 건너뜁니다.", persistToAudit: false)
            return
        }
        
        do {
            let savedURL = try await journalExporter.exportToCSV(
                records: executionRecords,
                isSimulation: isSimulation
            )
            self.lastExportedJournalURL = savedURL
            appendLog(level: .info, message: "매매 일지 CSV 저장 완료: " + savedURL.lastPathComponent, persistToAudit: false)
        } catch {
            appendLog(level: .error, message: "매매 일지 CSV 저장 실패: " + error.localizedDescription, persistToAudit: false)
        }
    }
    
    /// 마지막으로 내보낸 매매 일지 CSV 파일을 macOS Finder에서 선택하여 열어주는 메서드
    func revealLastJournalInFinder() {
        guard let url = lastExportedJournalURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    // [TradingJournalAndAuditService.swift - 블럭 3/3]
    func appendLog(
        level: TradingLogEntry.Level,
        symbol: String? = nil,
        message: String,
        persistToAudit: Bool = false,
        category: ApplicationLogCategory = .application,
        diagnosticLevel: DiagnosticLogLevel? = nil
    ) {
        let shouldPersist = persistToAudit || isCriticalEmergencyMessage(message)
        let severity: DiagnosticLogLevel
        if isCriticalEmergencyMessage(message) {
            severity = .critical
        } else if let diagnosticLevel {
            severity = diagnosticLevel
        } else {
            switch level {
            case .info, .signal, .trade: severity = .info
            case .warning: severity = .warning
            case .error: severity = .error
            }
        }
        let isDiagnosticEnabled = minimumLevel().includes(severity)
        let shouldDisplay = shouldPersist || isDiagnosticEnabled
        guard shouldDisplay else { return }

        let enrichedMessage = LogRedactor.redact(enrichMessageWithTRKoreanName(message))
        let resolvedCategory: ApplicationLogCategory = (level == .trade || level == .signal) ? .trading : category
        if isDiagnosticEnabled {
            diagnosticSink.write(level: severity, category: resolvedCategory, message: enrichedMessage)
        }
        let entry = TradingLogEntry(level: level, diagnosticLevel: severity, symbol: symbol, message: enrichedMessage)
        insertRecentLog(entry)
        
        if shouldPersist {
            let resolvedStockName = symbol.map { nameResolver.displayName(for: $0) } ?? "-"
            enqueueAuditLog(PendingAuditLog(entry: entry, stockName: resolvedStockName, isSimulation: isSimulationMode))
        }
    }

    private func insertRecentLog(_ entry: TradingLogEntry) {
        logs.insert(entry, at: 0)
        if logs.count > 500 {
            logs.removeLast(logs.count - 500)
        }
    }

    private func enqueueAuditLog(_ item: PendingAuditLog) {
        guard pendingAuditLogs.count + (isWritingAuditLog ? 1 : 0) < auditQueueCapacity else {
            reportAuditFailure("감사 로그 대기열이 가득 차 기록하지 못했습니다.")
            return
        }
        pendingAuditLogs.append(item)
        guard auditDrainTask == nil else { return }
        auditDrainTask = Task { await drainAuditLogs() }
    }

    func flushAuditLogs() async {
        while let task = auditDrainTask {
            await task.value
        }
    }

    private func drainAuditLogs() async {
        while !pendingAuditLogs.isEmpty {
            let item = pendingAuditLogs.removeFirst()
            isWritingAuditLog = true
            let saved = await auditWriter(item)
            isWritingAuditLog = false
            if !saved {
                reportAuditFailure("감사 로그 저장에 실패했습니다.")
            }
        }
        auditDrainTask = nil
    }

    private func reportAuditFailure(_ message: String) {
        diagnosticSink.write(level: .critical, category: .application, message: message)
        insertRecentLog(TradingLogEntry(level: .error, diagnosticLevel: .critical, message: message))
    }
    
    /// 로그 메시지 내 api-id:TR코드 뒤에 공식 API 명칭(예: api-id:au10001(접근토큰 발급))을 자동 병기하는 헬퍼 메서드
    private func enrichMessageWithTRKoreanName(_ message: String) -> String {
        var result = Self.addingTRNames(
            to: message,
            apiNames: KiwoomAPISpecMonitor.persistedAPINameMap()
        )
        if result.hasPrefix("[REST 응답]"), !result.contains("api-id:") {
            if result.contains("/oauth2/token") && !result.contains("(접근토큰 발급)") {
                result = result.replacingOccurrences(of: "/oauth2/token", with: "/oauth2/token(접근토큰 발급)")
            } else if result.contains("/api/dostk/ordr") && !result.contains("(주식주문)") {
                result = result.replacingOccurrences(of: "/api/dostk/ordr", with: "/api/dostk/ordr(주식주문)")
            } else if result.contains("/api/dostk/acnt") && !result.contains("(계좌평가현황요청)") {
                result = result.replacingOccurrences(of: "/api/dostk/acnt", with: "/api/dostk/acnt(계좌평가현황요청)")
            } else if result.contains("/api/dostk/chart") && !result.contains("(주식분봉차트조회요청)") {
                result = result.replacingOccurrences(of: "/api/dostk/chart", with: "/api/dostk/chart(주식분봉차트조회요청)")
            } else if result.contains("/api/dostk/mrkcond") && !result.contains("(주식호가요청)") {
                result = result.replacingOccurrences(of: "/api/dostk/mrkcond", with: "/api/dostk/mrkcond(주식호가요청)")
            } else if result.contains("/api/dostk/sect") && !result.contains("(업종현재가요청)") {
                result = result.replacingOccurrences(of: "/api/dostk/sect", with: "/api/dostk/sect(업종현재가요청)")
            }
        }
        return result
    }

    static func addingTRNames(to message: String, apiNames: [String: String]) -> String {
        var result = message
        let officialNames = Self.trKoreanNameMap.merging(apiNames) { _, officialName in officialName }
        for (code, koreanName) in officialNames {
            let target = "api-id:" + code
            let replacement = "api-id:" + code + "(" + koreanName + ")"
            if result.contains(target) && !result.contains(replacement) {
                result = result.replacingOccurrences(of: target, with: replacement)
            }
        }
        return result
    }
    
    /// 긴급 정지(Kill Switch) 및 일일 손실 한도 도달 등 최상위 안전 차단 로그 여부를 판별하는 헬퍼 메서드
    private func isCriticalEmergencyMessage(_ message: String) -> Bool {
        return message.contains("긴급 정지(Kill Switch)")
        || message.contains("일일 최대 손실 한도 도달")
    }
}
