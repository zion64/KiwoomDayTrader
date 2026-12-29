// [TradingJournalAndAuditService.swift - 블럭 1/1]
// ============================================================================
// 파일명: TradingJournalAndAuditService.swift
// 설명: 실시간 시스템 로그, API·WebSocket 수명주기 로깅, SwiftData 감사 로그 비동기 저장 및 CSV 매매일지 내보내기 전담 서비스
// 변경이력:
// 1. 2026-12-29 19:40, AutoTradingCoordinator에서 로깅·SwiftData 감사저장·CSV 일지 출력 책임을 독립 전담 객체로 분리
// ============================================================================

import Foundation
import Combine
import AppKit

/// 시스템 로그, 핵심 감사 로그 영구 저장 및 CSV 매매일지 내보내기를 전담하는 서비스 클래스
@MainActor
final class TradingJournalAndAuditService: ObservableObject {
    @Published private(set) var logs: [TradingLogEntry] = .init()
    @Published private(set) var executionRecords: [TradeExecutionRecord] = .init()
    @Published private(set) var lastExportedJournalURL: URL?
    
    private let nameResolver: StockNameResolver
    private let journalExporter: TradeJournalExporter
    private let isSimulationMode: Bool
    
    /// 종목명 리졸버, CSV 일지 내보내기 유틸리티 및 시뮬레이션 여부를 주입받아 초기화하는 생성자
    init(
        nameResolver: StockNameResolver,
        journalExporter: TradeJournalExporter = TradeJournalExporter(),
        isSimulationMode: Bool
    ) {
        self.nameResolver = nameResolver
        self.journalExporter = journalExporter
        self.isSimulationMode = isSimulationMode
        
        Task.detached(priority: .utility) {
            await TradingAuditLogStoreActor.shared.purgeOldLogs(olderThanDays: 30)
            let restored = await TradingAuditLogStoreActor.shared.fetchRecentAuditLogs(limit: 200)
            if !restored.isEmpty {
                await MainActor.run { [weak self] in
                    guard let self = self, self.logs.isEmpty else { return }
                    self.logs = restored
                }
            }
        }
    }
    
    /// 시스템 설정의 API 호출기록 로깅 스위치가 활성화된 경우에만 REST API 요청·응답 로그를 기록하는 메서드
    func recordApiCallLog(symbol: String, message: String, isError: Bool) {
        guard SystemSettingsStore.current.enableApiCallLogging else { return }
        appendLog(level: isError ? .error : .info, symbol: symbol, message: message)
    }
    
    /// WebSocket 연결·로그인·구독·해지·재연결 이벤트를 실시간 시스템 로그에 즉시 기록하는 메서드
    func recordWebSocketLifecycleLog(symbol: String?, message: String, isError: Bool) {
        appendLog(level: isError ? .error : .info, symbol: symbol, message: message)
    }
    
    /// 체결된 매수·매도 거래 기록을 당일 체결 이력 배열에 추가하는 메서드
    func appendExecutionRecord(_ record: TradeExecutionRecord) {
        executionRecords.append(record)
    }
    
    /// 당일 체결 내역을 CSV 파일로 내보내고 저장된 파일 경로를 갱신하는 메서드
    func exportDailyJournal(isSimulation: Bool) async {
        guard !executionRecords.isEmpty else {
            appendLog(level: .warning, message: "저장할 당일 체결 내역이 없어 CSV 생성을 건너뜁니다.")
            return
        }
        
        do {
            let savedURL = try await journalExporter.exportToCSV(
                records: executionRecords,
                isSimulation: isSimulation
            )
            self.lastExportedJournalURL = savedURL
            appendLog(level: .info, message: "매매 일지 CSV 저장 완료: " + savedURL.lastPathComponent)
        } catch {
            appendLog(level: .error, message: "매매 일지 CSV 저장 실패: " + error.localizedDescription)
        }
    }
    
    /// 마지막으로 내보낸 매매 일지 CSV 파일을 macOS Finder에서 선택하여 열어주는 메서드
    func revealLastJournalInFinder() {
        guard let url = lastExportedJournalURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    
    /// 실시간 시스템 로그에 항목을 추가하고 핵심 감사 로그는 SwiftData에 비동기 영구 저장하는 메서드
    func appendLog(level: TradingLogEntry.Level, symbol: String? = nil, message: String) {
        let entry = TradingLogEntry(level: level, symbol: symbol, message: message)
        logs.insert(entry, at: 0)
        if logs.count > 500 {
            logs.removeLast(logs.count - 500)
        }
        
        if shouldPersistToAuditStore(level: level, message: message) {
            let resolvedStockName = symbol.map { nameResolver.displayName(for: $0) } ?? "-"
            let isSim = isSimulationMode
            Task.detached(priority: .utility) {
                await TradingAuditLogStoreActor.shared.appendAuditLog(
                    id: entry.id,
                    timestamp: entry.timestamp,
                    levelRaw: entry.level.rawValue,
                    symbol: entry.symbol,
                    stockName: resolvedStockName,
                    message: entry.message,
                    isSimulation: isSim
                )
            }
        }
    }
    
    /// 주문·체결(.trade), 오류(.error) 및 긴급정지·손실한도·사이드카·보호가드 등 핵심 경고(.warning)만 선별하는 판별 헬퍼 메서드
    private func shouldPersistToAuditStore(level: TradingLogEntry.Level, message: String) -> Bool {
        switch level {
        case .trade, .error:
            return true
        case .warning:
            return message.contains("긴급 정지")
            || message.contains("손실 한도")
            || message.contains("일괄")
            || message.contains("차단")
            || message.contains("보류")
            || message.contains("거부")
            || message.contains("사이드카")
        case .info, .signal:
            return false
        }
    }
}
