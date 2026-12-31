// [TradingJournalAndAuditService.swift - 블럭 1/3]
// ============================================================================
// 파일명: TradingJournalAndAuditService.swift
// 설명: 2계층 로깅(1. 주문요청·체결응답 영구 SwiftData 감사 로깅 vs 2. 디버깅 모드 ON 전용 휘발성 UI 로깅), TR 한글명칭 병기 및 CSV 매매일지 전담 서비스
// 변경이력:
// 1. 2026-12-29 19:40, AutoTradingCoordinator에서 로깅·SwiftData 감사저장·CSV 일지 출력 책임을 독립 전담 객체로 분리
// 2. 2026-12-31 10:30, persistToAudit 파라미터 도입 — 주문요청·체결응답은 디버깅 ON/OFF 무관하게 영구 저장하고 일반/디버깅 로그는 enableDebugMode ON 시에만 UI 기록
// 3. 2026-12-31 10:45, 디버깅 스위치가 OFF 상태라도 접근토큰 발급(au10001 · /oauth2/token) 호출·응답은 항상 기본 로깅 대상으로 표시하도록 보강
// 4. 2026-12-31 11:02, REST API 로깅 시 모든 TR 코드 옆에 공식 한글명칭(예: api-id:au10001(접근토큰발급)) 자동 병기 추가
// ============================================================================

import Foundation
import Combine
import AppKit

/// 시스템 로그, 2계층 감사 로그 영구 저장 및 CSV 매매일지 내보내기를 전담하는 서비스 클래스
@MainActor
final class TradingJournalAndAuditService: ObservableObject {
    @Published private(set) var logs: [TradingLogEntry] = .init()
    @Published private(set) var executionRecords: [TradeExecutionRecord] = .init()
    @Published private(set) var lastExportedJournalURL: URL?
    
    private let nameResolver: StockNameResolver
    private let journalExporter: TradeJournalExporter
    private let isSimulationMode: Bool
    
    /// 키움 REST API TR 코드별 공식 한글명칭 매핑 테이블
    private static let trKoreanNameMap: [String: String] = [
        "au10001": "접근토큰발급",
        "kt10000": "주식매수주문",
        "kt10001": "주식매도주문",
        "kt10002": "주식정정주문",
        "kt10003": "주식취소주문",
        "kt00004": "계좌평가현황요청",
        "ka10001": "주식기본정보요청",
        "ka10003": "주식체결정보요청",
        "ka10004": "주식호가요청",
        "ka10080": "주식분봉차트조회요청",
        "ka10099": "전종목코드리스트요청",
        "ka20001": "업종현재가요청"
    ]
    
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
    
    // [TradingJournalAndAuditService.swift - 블럭 2/3]
    /// REST API 요청·응답 로그를 기록하는 메서드 (TR 코드에 한글명칭 병기, 주문·체결 영구 저장, au10001 기본 UI 로깅)
    func recordApiCallLog(symbol: String, message: String, isError: Bool, persistToAudit: Bool = false) {
        let isOrderAudit = persistToAudit || isOrderExecutionApiMessage(message)
        let isTokenAuth = isTokenAuthApiMessage(message)
        
        if !isOrderAudit && !isTokenAuth {
            guard SystemSettingsStore.current.enableApiCallLogging else { return }
        }
        
        let shouldPersist = isOrderAudit || (isTokenAuth && isError)
        let forceDisplay = isTokenAuth
        
        appendLog(
            level: isError ? .error : (isOrderAudit ? .trade : .info),
            symbol: symbol,
            message: message,
            persistToAudit: shouldPersist,
            forceDisplayWhenDebugOff: forceDisplay
        )
    }
    
    /// WebSocket 연결·로그인·구독·해지·재연결 이벤트를 디버깅 모드 ON 시 UI 시스템 로그에 기록하는 메서드 (SwiftData 미저장)
    func recordWebSocketLifecycleLog(symbol: String?, message: String, isError: Bool) {
        appendLog(level: isError ? .error : .info, symbol: symbol, message: message, persistToAudit: false)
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
    /// 1) 영구 감사 로그(persistToAudit)는 항상 UI+SwiftData 저장, 2) 기본 표시(forceDisplayWhenDebugOff)는 디버깅 OFF에서도 UI 표시, 3) 일반 로그는 디버깅 ON 시에만 UI 표시
    func appendLog(
        level: TradingLogEntry.Level,
        symbol: String? = nil,
        message: String,
        persistToAudit: Bool = false,
        forceDisplayWhenDebugOff: Bool = false
    ) {
        let shouldPersist = persistToAudit || isCriticalEmergencyMessage(message)
        let shouldDisplay = shouldPersist || forceDisplayWhenDebugOff || isTokenAuthApiMessage(message) || SystemSettingsStore.current.enableDebugMode
        guard shouldDisplay else { return }
        
        let enrichedMessage = enrichMessageWithTRKoreanName(message)
        let entry = TradingLogEntry(level: level, symbol: symbol, message: enrichedMessage)
        logs.insert(entry, at: 0)
        if logs.count > 500 {
            logs.removeLast(logs.count - 500)
        }
        
        if shouldPersist {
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
    
    /// 로그 메시지 내 api-id:TR코드 뒤에 공식 한글명칭(예: api-id:au10001(접근토큰발급))을 자동 병기하는 헬퍼 메서드
    private func enrichMessageWithTRKoreanName(_ message: String) -> String {
        var result = message
        for (code, koreanName) in Self.trKoreanNameMap {
            let target = "api-id:" + code
            let replacement = "api-id:" + code + "(" + koreanName + ")"
            if result.contains(target) && !result.contains(replacement) {
                result = result.replacingOccurrences(of: target, with: replacement)
            }
        }
        if result.hasPrefix("[REST 응답]"), !result.contains("api-id:") {
            if result.contains("/oauth2/token") && !result.contains("(접근토큰발급)") {
                result = result.replacingOccurrences(of: "/oauth2/token", with: "/oauth2/token(접근토큰발급)")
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
    
    /// REST API 메시지가 키움 주식 주문(kt10000 매수 · kt10001 매도 · kt10002 정정 · kt10003 취소) 요청·응답인지 판별하는 헬퍼 메서드
    private func isOrderExecutionApiMessage(_ message: String) -> Bool {
        return message.contains("api-id:kt10000")
        || message.contains("api-id:kt10001")
        || message.contains("api-id:kt10002")
        || message.contains("api-id:kt10003")
        || message.contains("/api/dostk/ordr")
    }
    
    /// REST API 메시지가 키움 OAuth 접근토큰 발급(au10001 · /oauth2/token) 요청·응답인지 판별하는 헬퍼 메서드
    private func isTokenAuthApiMessage(_ message: String) -> Bool {
        return message.contains("api-id:au10001") || message.contains("/oauth2/token")
    }
    
    /// 긴급 정지(Kill Switch) 및 일일 손실 한도 도달 등 최상위 안전 차단 로그 여부를 판별하는 헬퍼 메서드
    private func isCriticalEmergencyMessage(_ message: String) -> Bool {
        return message.contains("긴급 정지(Kill Switch)")
        || message.contains("일일 최대 손실 한도 도달")
    }
}

