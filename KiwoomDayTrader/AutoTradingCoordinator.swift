// [AutoTradingCoordinator.swift - 블럭 1/8]
// ============================================================================
// 파일명: AutoTradingCoordinator.swift
// 설명: 실시간 시세·정규장종가 보존·주문체결(00/04)·업종지수(0J) 스트림, WebSocket 수명주기 로깅, 80ms 고속 UI 스로틀링 및 감사 로그 저장 모듈
// 변경이력:
// 1. 2026-12-26 12:43, 모든 원화 금액 로그 및 알림을 천 단위 콤마 형식으로 표준화
// 2. 2026-12-26 18:45, 관리·거래정지·투자주의/경고/위험·환기·스팩(SPAC) 종목 신규 매수 원천 차단 가드 추가
// 3. 2026-12-26 18:55, 코스피·코스닥 시장 국면 '급락 경계' 판정 시 해당 시장 소속 종목 신규 매수 자동 방어 가드 추가
// 4. 2026-12-26 19:42, 개별 종목 카드에서 지정가·시장가 수동 매수 및 수동 매도를 즉시 실행하는 placeManualOrder 메서드 추가
// 5. 2026-12-26 21:58, 키움 REST API 호출 URL 및 요청·응답 내역을 실시간 시스템 로그에 기록하는 recordApiCallLog 추가
// 6. 2026-12-27 00:40, NXT 지원 여부 검증, 거래소 설정 및 API 호출 로깅 필터링을 상위 조율자로 통합
// 7. 2026-12-27 09:58, WebSocket 주문체결(00)·잔고(04) 실시간 통보 연동으로 주문 직후 중복 잔고조회 REST API 호출 제거
// 8. 2026-12-27 10:52, WebSocket 실시간 업종지수(0J) 스트림 구독 및 indexService.applyRealtimeSectorTick 즉시 전달 연결
// 9. 2026-12-27 14:42, 긴급 정지(Kill Switch) 발동 시 구체적인 발동 원인(일일 손실한도 도달 vs 사용자 수동 클릭) 로깅 및 알림 표시 추가
// 10. 2026-12-27 15:30, NXT 애프터마켓(15:40~20:00) 지정가 안전 가드 및 KRX·NXT(메이커/테이커) 차등 왕복 거래비용률 손익 계산 연동
// 11. 2026-12-27 17:45, 장시간 가동 시 UI 속도 저하 방지를 위해 배치 UI 스로틀링, 1.5초 주기 캔들 동기화 및 제외 종목 메모리 회수 추가
// 12. 2026-12-27 18:16, 매매 전략 교체 완료 로그에 현재 선택된 프리셋 이름(presetName)을 우선 표기하도록 개선
// 13. 2026-12-27 20:18, 체결 기록 생성 시 해당 종목의 최신 틱 시각(chartCandleTimestamp)을 함께 기록해 시뮬레이션·실전 차트 마커 위치 정밀 일치
// 14. 2026-12-27 23:40, 주문·체결·오류·긴급정지 등 핵심 감사 로그만 전용 SwiftData(TradingAuditLogsV1.store)에 백그라운드 비동기 저장 및 시작 시 복원 추가
// 15. 2026-12-28 00:02, 자동·수동·일괄청산 주문 실행 직전(📤 주문 전송) 감사 로그 기록 추가
// 16. 2026-12-28 08:52, 호가창 체감 시차 단축을 위해 UI 배치 플러시 주기를 80ms로 단축하고 실제 체결(0B) 스냅샷이 0D 호가 단독 갱신에 덮어쓰이지 않도록 우선 보존
// 17. 2026-12-29 08:25, WebSocket 연결·구독·해지·종료 시스템 로그 기록 및 무중단 구독 최우선 전송·백그라운드 분봉 워밍업 분리
// 18. 2026-12-29 17:40, 애프터마켓 10호가 '종' 배지 정확한 표시를 위해 정규장(15:30 이전) 마지막 종가(regularClosePriceMap) 보존·워밍업 추출 추가
// ============================================================================

import Foundation
import Combine
import AppKit

/// 실시간 시세 스트림 및 자동매매 주문 엔진을 분리 제어하는 최상위 조율자 클래스
@MainActor
final class AutoTradingCoordinator: ObservableObject {
    @Published private(set) var logs: [TradingLogEntry] = .init()
    @Published private(set) var executionRecords: [TradeExecutionRecord] = .init()
    @Published private(set) var liveMetricsMap: [String: SymbolLiveMetrics] = .init()
    @Published private(set) var liveCandlesMap: [String: [CandleTimeframeOption: [IntradayCandleBar]]] = .init()
    @Published private(set) var regularClosePriceMap: [String: Int] = .init()
    @Published private(set) var mutedSymbols: Set<String> = .init()
    @Published private(set) var isStreaming: Bool = false
    @Published private(set) var isAutoTradingEnabled: Bool = false
    @Published private(set) var accountSummary: AccountSummary = .empty
    @Published private(set) var isRefreshingAccount: Bool = false
    @Published private(set) var lastExportedJournalURL: URL?
    @Published private(set) var dailyRiskGuard: DailyRiskGuard = DailyRiskGuard(maxDailyLossAmount: 150_000)
    @Published private(set) var cashOrderGuard: CashOrderGuard = CashOrderGuard(preventMarginTrading: true)
    @Published private(set) var isDailyLossLimitTriggered: Bool = false
    
    /// 시세 수신 또는 자동매매 가동 중 여부를 반환하는 계산 프로퍼티
    var isRunning: Bool { isStreaming || isAutoTradingEnabled }
    /// 현재 적용 중인 종목당 최대 투입한도액(원)을 반환하는 계산 프로퍼티
    var currentMaxBudgetPerSymbol: Int { maxBudgetPerSymbol }
    
    let nameResolver: StockNameResolver
    
    private let marketStream: MarketStreamProtocol
    private let strategyEngine: BasketStrategyEngine
    private let orderExecutor: OrderExecutingProtocol
    private let accountClient: AccountQueryingProtocol
    private let minuteChartClient: MinuteChartQueryingProtocol?
    private let journalExporter: TradeJournalExporter
    private let stateActor: TradingStateActor
    private let scheduler: MarketScheduler
    
    private weak var indexService: MarketOverviewIndexService?
    private var streamTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var sectorTask: Task<Void, Never>?
    private var uiFlushTask: Task<Void, Never>?
    
    // 초당 수십~수백 건의 실시간 틱을 80ms 단위로 묶어 UI에 일괄 반영하는 고속 스로틀링 버퍼
    private var pendingMetricsBuffer: [String: SymbolLiveMetrics] = .init()
    private var pendingTradePrioritySymbols: Set<String> = .init()
    private var pendingLivePriceBuffer: [String: Int] = .init()
    private var latestTickTimestampMap: [String: Date] = .init()
    private var lastCandleSyncTime: [String: Date] = .init()
    
    private var hasReceivedLiveExecutionNotice: Bool = false
    private var maxBudgetPerSymbol: Int
    private var loggedRestrictedSymbols: Set<String> = .init()
    private var lastMarketCrashLogTime: [String: Date] = .init()
    private let seoulTimeZone = TimeZone(identifier: "Asia/Seoul")!
    
    /// 실시간 시세·주문집행·계좌·전략엔진·스케줄러 의존성을 주입받아 조율자를 초기화하는 생성자
    init(
        marketStream: MarketStreamProtocol,
        strategyEngine: BasketStrategyEngine,
        orderExecutor: OrderExecutingProtocol,
        accountClient: AccountQueryingProtocol,
        minuteChartClient: MinuteChartQueryingProtocol? = nil,
        nameResolver: StockNameResolver,
        stateActor: TradingStateActor,
        scheduler: MarketScheduler,
        journalExporter: TradeJournalExporter = TradeJournalExporter(),
        maxBudgetPerSymbol: Int = 1_000_000
    ) {
        self.marketStream = marketStream
        self.strategyEngine = strategyEngine
        self.orderExecutor = orderExecutor
        self.accountClient = accountClient
        self.minuteChartClient = minuteChartClient
        self.nameResolver = nameResolver
        self.stateActor = stateActor
        self.scheduler = scheduler
        self.journalExporter = journalExporter
        self.maxBudgetPerSymbol = maxBudgetPerSymbol
        
        TradeNotificationService.shared.requestAuthorizationIfNeeded()
        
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
    
    /// 시스템 설정의 API 호출기록 로깅 스위치가 활성화된 경우에만 REST URL 및 요청·응답 내역을 기록하는 메서드
    func recordApiCallLog(symbol: String, message: String, isError: Bool) {
        guard SystemSettingsStore.current.enableApiCallLogging else { return }
        appendLog(level: isError ? .error : .info, symbol: symbol, message: message)
    }
    
    /// WebSocket 연결·인증·구독·해지·재연결·종료 이벤트를 실시간 시스템 로그에 즉시 기록하는 메서드
    func recordWebSocketLifecycleLog(symbol: String?, message: String, isError: Bool) {
        appendLog(level: isError ? .error : .info, symbol: symbol, message: message)
    }
    
    /// 코스피·코스닥 시장 국면 연동을 위해 상위 MarketOverviewIndexService를 바인딩하는 메서드
    func bindIndexService(_ service: MarketOverviewIndexService) {
        self.indexService = service
    }
    
    /// 개별 종목의 신규 매수 일시 중지(뮤트) 상태를 토글하는 메서드
    func toggleMuteSymbol(_ symbol: String) {
        if mutedSymbols.contains(symbol) {
            mutedSymbols.remove(symbol)
            appendLog(level: .info, symbol: symbol, message: "매수 일시 중지(뮤트) 해제 - 신규 매수 진입 재개")
        } else {
            mutedSymbols.insert(symbol)
            appendLog(level: .warning, symbol: symbol, message: "매수 일시 중지(뮤트) 설정 - 시세 관찰만 유지하고 신규 매수 차단")
        }
    }
    
    // [AutoTradingCoordinator.swift - 블럭 2/8]
    /// 감시 바스켓 변경 시 WebSocket 무중단 구독 갱신을 최우선으로 즉시 실행하고 과거 분봉은 백그라운드로 워밍업하는 메서드
    func updateWatchlist(_ watchlist: [String]) async {
        let combinedSymbols = Array(Set(watchlist).union(accountSummary.holdings.map { $0.symbol }))
        let activeSet = Set(combinedSymbols)
        
        // 바스켓에서 제거된 종목의 UI 캐시 및 스로틀링 버퍼를 즉시 정리해 메모리 누적 방지
        for stale in liveMetricsMap.keys where !activeSet.contains(stale) {
            liveMetricsMap.removeValue(forKey: stale)
            liveCandlesMap.removeValue(forKey: stale)
            regularClosePriceMap.removeValue(forKey: stale)
            pendingMetricsBuffer.removeValue(forKey: stale)
            pendingTradePrioritySymbols.remove(stale)
            pendingLivePriceBuffer.removeValue(forKey: stale)
            latestTickTimestampMap.removeValue(forKey: stale)
            lastCandleSyncTime.removeValue(forKey: stale)
        }
        
        await strategyEngine.updateWatchlist(combinedSymbols)
        
        let newlyAdded = combinedSymbols.filter { liveMetricsMap[$0] == nil }
        
        // 실시간 시세 수신 중이면 REST 워밍업 대기 없이 WebSocket 무중단 구독 갱신을 최우선으로 즉시 전송
        if isStreaming {
            do {
                try await marketStream.subscribe(symbols: combinedSymbols)
                if !newlyAdded.isEmpty {
                    appendLog(level: .info, message: "바스켓 변경 반영 - 실시간 시세 무중단 구독 갱신 (" + String(combinedSymbols.count) + "개 종목)")
                }
            } catch {
                appendLog(level: .error, message: "바스켓 변경 시세 구독 실패: " + error.localizedDescription)
            }
        }
        
        if !newlyAdded.isEmpty {
            Task { [weak self] in
                await self?.warmupHistoricalCandles(for: newlyAdded)
            }
        }
        
        await nameResolver.resolveSymbols(combinedSymbols)
        for symbol in combinedSymbols {
            if let blockReason = nameResolver.autoTradeBlockReason(for: symbol),
               !loggedRestrictedSymbols.contains(symbol) {
                loggedRestrictedSymbols.insert(symbol)
                appendLog(
                    level: .warning,
                    symbol: symbol,
                    message: "⚠️ 자동매매 진입 차단 대상 감지 (" + blockReason + ") - 시세 조회만 허용되며 신규 매수는 자동 차단됩니다."
                )
            }
        }
    }
    
    /// 계좌 예수금 및 보유종목 평가현황을 조회하여 잔고 상태와 전략 엔진 보유단가를 동기화하는 메서드
    func refreshAccountSummary() async {
        guard !isRefreshingAccount else { return }
        isRefreshingAccount = true
        defer { isRefreshingAccount = false }
        
        do {
            let summary = try await accountClient.fetchAccountSummary()
            self.accountSummary = summary
            
            var discoveredNames: [String: String] = .init()
            for holding in summary.holdings {
                discoveredNames[holding.symbol] = holding.symbolName
                await strategyEngine.recordEntryFill(symbol: holding.symbol, filledPrice: holding.averageBuyPrice)
            }
            nameResolver.registerKnownNames(discoveredNames)
            await stateActor.syncHoldings(from: summary.holdings)
        } catch {
            appendLog(level: .error, message: "계좌 평가현황 조회 실패: " + error.localizedDescription)
        }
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
    
    /// 앱 시작 시 계좌·분봉 REST 조회를 기다리지 않고 WebSocket 실시간 스트림을 0.00초 만에 즉시 개통하며 계좌·분봉은 백그라운드 병렬 동기화하는 메서드
    func startMarketStreaming(watchlist: [String]) async {
        guard !isStreaming else { return }
        isStreaming = true
        
        let initialSymbols = Array(Set(watchlist).union(accountSummary.holdings.map { $0.symbol }))
        await strategyEngine.updateWatchlist(initialSymbols)
        
        appendLog(level: .info, message: "실시간 시세·업종지수(0J)·체결통보(00/04) 즉시 수신 시작 (" + String(initialSymbols.count) + "개 종목)")
        startUIBatchFlushLoop()
        
        let noticeStream = await marketStream.executionNoticeStream()
        let sectorStream = await marketStream.sectorIndexStream()
        let tickStream = await marketStream.connectAndStream()
        do {
            try await marketStream.subscribe(symbols: initialSymbols)
        } catch {
            appendLog(level: .error, message: "관심종목 시세 구독 실패: " + error.localizedDescription)
        }
        
        noticeTask = Task { [weak self] in
            for await notice in noticeStream {
                guard let self = self, !Task.isCancelled else { break }
                await self.handleExecutionNotice(notice)
            }
        }
        
        sectorTask = Task { [weak self] in
            for await sectorTick in sectorStream {
                guard let self = self, !Task.isCancelled else { break }
                self.indexService?.applyRealtimeSectorTick(sectorTick)
            }
        }
        
        streamTask = Task { [weak self] in
            for await tick in tickStream {
                guard let self = self, !Task.isCancelled else { break }
                await self.handleIncomingTick(tick)
            }
        }
        
        // 계좌 평가현황 조회 및 과거 1분봉 워밍업은 실시간 WebSocket 수신과 병렬로 백그라운드 실행하여 초기 카드 렌더링 지연 제거
        Task { [weak self] in
            guard let self = self else { return }
            await self.refreshAccountSummary()
            let mergedSymbols = Array(Set(watchlist).union(self.accountSummary.holdings.map { $0.symbol }))
            if mergedSymbols.count != initialSymbols.count {
                await self.strategyEngine.updateWatchlist(mergedSymbols)
                try? await self.marketStream.subscribe(symbols: mergedSymbols)
            }
            await self.warmupHistoricalCandles(for: mergedSymbols)
        }
    }
    
    // [AutoTradingCoordinator.swift - 블럭 3/8]
    /// 80ms(초당 12.5회) 주기로 UI 스로틀링 버퍼를 일괄 플러시하여 호가창 즉각 반응성과 UI 부하 균형을 맞추는 루프
    private func startUIBatchFlushLoop() {
        uiFlushTask?.cancel()
        uiFlushTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 80_000_000)
                guard let self = self, !Task.isCancelled else { break }
                self.flushPendingUIUpdates()
            }
        }
    }
    
    /// 대기 중인 실시간 현재가 및 지표 버퍼를 한 번에 @Published 상태에 반영하는 헬퍼 메서드
    private func flushPendingUIUpdates() {
        if !pendingLivePriceBuffer.isEmpty {
            let priceBatch = pendingLivePriceBuffer
            pendingLivePriceBuffer.removeAll(keepingCapacity: true)
            for (symbol, price) in priceBatch {
                accountSummary.updateLivePrice(symbol: symbol, newPrice: price)
            }
        }
        
        if !pendingMetricsBuffer.isEmpty {
            let metricsBatch = pendingMetricsBuffer
            pendingMetricsBuffer.removeAll(keepingCapacity: true)
            pendingTradePrioritySymbols.removeAll(keepingCapacity: true)
            for (symbol, metrics) in metricsBatch {
                liveMetricsMap[symbol] = metrics
            }
        }
    }
    
    /// 실시간 WebSocket 시세·업종지수·체결통보 스트림을 모두 안전하게 종료하는 메서드
    func stopMarketStreaming() async {
        if isAutoTradingEnabled {
            await stopAutoTrading()
        }
        isStreaming = false
        uiFlushTask?.cancel()
        uiFlushTask = nil
        flushPendingUIUpdates()
        streamTask?.cancel()
        streamTask = nil
        noticeTask?.cancel()
        noticeTask = nil
        sectorTask?.cancel()
        sectorTask = nil
        hasReceivedLiveExecutionNotice = false
        await marketStream.disconnect()
        appendLog(level: .info, message: "실시간 시세 수신 종료 완료")
    }
    
    /// 자동매매 엔진과 시장 운영 스케줄러 감시를 시작하는 메서드
    func startAutoTrading(watchlist: [String]) async {
        let currentPnL = TradePerformanceSummary.calculate(from: executionRecords).totalRealizedPnL
        if dailyRiskGuard.isLossLimitBreached(cumulativeRealizedPnL: currentPnL) {
            let limitText = CurrencyFormatter.formatKRW(dailyRiskGuard.maxDailyLossAmount)
            appendLog(level: .error, message: "일일 최대 손실 한도(-" + limitText + ") 초과 상태로 자동매매 시작이 차단되었습니다.")
            return
        }
        
        if !isStreaming {
            await startMarketStreaming(watchlist: watchlist)
        } else {
            await updateWatchlist(watchlist)
        }
        
        guard !isAutoTradingEnabled else { return }
        isAutoTradingEnabled = true
        isDailyLossLimitTriggered = false
        await stateActor.setKillSwitch(false)
        
        let marginModeText = cashOrderGuard.preventMarginTrading ? "미수차단(현금100%)" : "미수허용(증거금률적용)"
        let limitText = CurrencyFormatter.formatKRW(dailyRiskGuard.maxDailyLossAmount)
        appendLog(level: .info, message: "자동매매 시작 (" + marginModeText + ", 일일 손실한도: -" + limitText + ")")
        
        scheduler.startMonitoring { [weak self] in
            await self?.liquidateAllPositions()
        }
    }
    
    /// 자동매매 주문을 중단하되 실시간 시세 수신은 유지하는 메서드
    func stopAutoTrading() async {
        guard isAutoTradingEnabled else { return }
        isAutoTradingEnabled = false
        scheduler.stopMonitoring()
        appendLog(level: .info, message: "자동매매 종료 완료 (실시간 시세 수신은 계속 유지됨)")
    }
    
    /// 자동매매와 실시간 시세 수신을 모두 중단하는 메서드
    func stopTrading() async {
        await stopAutoTrading()
        await stopMarketStreaming()
    }
    
    /// 과거 1분봉 데이터를 조회하여 이평선 각도·VWAP을 워밍업하고 애프터마켓에서는 15:30 정규장 종가를 함께 추출하는 메서드
    func warmupHistoricalCandles(for symbols: [String]) async {
        guard let chartClient = minuteChartClient, !symbols.isEmpty else { return }
        await nameResolver.resolveSymbols(symbols)
        await strategyEngine.updateWatchlist(symbols)
        
        let fetchCount = isAfterRegularMarketClose(at: Date()) ? 420 : 60
        var warmedCount = 0
        for symbol in symbols {
            if let bars = try? await chartClient.fetchRecent1MinBars(symbol: symbol, count: fetchCount), !bars.isEmpty {
                if let extractedClose = extractTodayRegularClosePrice(from: bars), extractedClose > 0 {
                    regularClosePriceMap[symbol] = extractedClose
                }
                if let initialMetrics = await strategyEngine.seedHistoricalCandles(symbol: symbol, bars: bars) {
                    if let existing = liveMetricsMap[symbol] {
                        liveMetricsMap[symbol] = SymbolLiveMetrics(
                            symbol: existing.symbol,
                            lastUpdated: existing.lastUpdated,
                            currentPrice: existing.currentPrice,
                            intradayOpenPrice: existing.intradayOpenPrice > 0 ? existing.intradayOpenPrice : initialMetrics.intradayOpenPrice,
                            intradayHighPrice: existing.intradayHighPrice > 0 ? existing.intradayHighPrice : initialMetrics.intradayHighPrice,
                            intradayLowPrice: existing.intradayLowPrice > 0 ? existing.intradayLowPrice : initialMetrics.intradayLowPrice,
                            vwapPrice: initialMetrics.vwapPrice,
                            vwapDeviationPercent: initialMetrics.vwapDeviationPercent,
                            angleMA3: initialMetrics.angleMA3,
                            angleMA5: initialMetrics.angleMA5,
                            angleMA20: initialMetrics.angleMA20,
                            bidAskRatio: existing.bidAskRatio,
                            buyPressure: existing.buyPressure,
                            defenseRatio: existing.defenseRatio,
                            cancellationRate: existing.cancellationRate,
                            sentimentScore: existing.sentimentScore,
                            sentimentRegime: existing.sentimentRegime,
                            totalAskVolume: existing.totalAskVolume,
                            totalBidVolume: existing.totalBidVolume,
                            askLevels: existing.askLevels,
                            bidLevels: existing.bidLevels,
                            recentTrades: existing.recentTrades
                        )
                    } else {
                        liveMetricsMap[symbol] = initialMetrics
                    }
                }
                liveCandlesMap[symbol] = await strategyEngine.getCandleSnapshot(for: symbol)
                lastCandleSyncTime[symbol] = Date()
                warmedCount += 1
            }
        }
        if warmedCount > 0 {
            appendLog(level: .info, message: "종목 현재가 및 분봉 차트 동기화 완료 (" + String(warmedCount) + "개 종목)")
        }
    }
    
    /// 현재 시각(KST)이 당일 정규장 마감 시각(15:30) 이후인지 판별하는 헬퍼 메서드
    private func isAfterRegularMarketClose(at date: Date) -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = seoulTimeZone
        let comps = cal.dateComponents([.hour, .minute], from: date)
        let nowMinutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        let sys = SystemSettingsStore.current
        let customSchedule = KRXMarketHolidayCalendar.customTradingSchedule(for: date)
        let closeMinutes = customSchedule.map { $0.closeHour * 60 + $0.closeMinute }
        ?? (sys.marketCloseHour * 60 + sys.marketCloseMinute)
        return nowMinutes > closeMinutes
    }
    
    /// 당일 1분봉 배열에서 정규장 마감 시각(15:30 KST) 이전 마지막 봉의 종가를 추출하는 헬퍼 메서드
    private func extractTodayRegularClosePrice(from bars: [IntradayCandleBar]) -> Int? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = seoulTimeZone
        let now = Date()
        let todayComps = cal.dateComponents([.year, .month, .day], from: now)
        let sys = SystemSettingsStore.current
        let customSchedule = KRXMarketHolidayCalendar.customTradingSchedule(for: now)
        let closeMinutes = customSchedule.map { $0.closeHour * 60 + $0.closeMinute }
        ?? (sys.marketCloseHour * 60 + sys.marketCloseMinute)
        
        let regularBars = bars.filter { bar in
            let barDate = Date(timeIntervalSince1970: TimeInterval(bar.bucketStartEpoch))
            let bComps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: barDate)
            guard bComps.year == todayComps.year,
                  bComps.month == todayComps.month,
                  bComps.day == todayComps.day else {
                return false
            }
            let barMinutes = (bComps.hour ?? 0) * 60 + (bComps.minute ?? 0)
            return barMinutes <= closeMinutes
        }
        return regularBars.last?.close
    }
    
    /// 긴급 정지(Kill Switch)를 발동하고 구체적인 발동 원인을 로그와 알림에 명시적으로 기록하는 메서드
    func triggerEmergencyStop(reason: String = "사용자 수동 KILL SWITCH 버튼 클릭") async {
        await stateActor.setKillSwitch(true)
        await stopTrading()
        appendLog(
            level: .warning,
            message: "🚨 긴급 정지(Kill Switch) 발동 [사유: " + reason + "] - 모든 자동매매 및 시세 스트림 중단됨"
        )
        TradeNotificationService.shared.notify(
            category: .emergencyOrRiskBreach,
            title: "🚨 긴급 정지(Kill Switch) 발동",
            body: "사유: " + reason + " · 모든 자동매매 및 신규 주문이 차단되었습니다."
        )
    }
    
    // [AutoTradingCoordinator.swift - 블럭 4/8]
    /// 활성 매매 전략·예산·손실한도·미수차단 설정을 실시간 반영하는 메서드
    func updateTradingConfiguration(
        newStrategy: TradingStrategyProtocol? = nil,
        presetName: String? = nil,
        angleTimeframe: CandleTimeframeOption? = nil,
        newBudget: Int? = nil,
        newDailyLossLimit: Int? = nil,
        preventMarginTrading: Bool? = nil
    ) async {
        if let strategy = newStrategy {
            await strategyEngine.updateStrategy(strategy, angleTimeframe: angleTimeframe)
            let tfSuffix = angleTimeframe.map { " [" + $0.rawValue + " 기준]" } ?? ""
            let presetPrefix = presetName.map { "[" + $0 + "] · " } ?? ""
            appendLog(level: .info, message: "매매 전략 교체 완료: " + presetPrefix + strategy.strategyName + tfSuffix)
        }
        if let budget = newBudget {
            self.maxBudgetPerSymbol = budget
            appendLog(level: .info, message: "종목당 최대 투입 예산 변경: " + CurrencyFormatter.formatKRW(budget))
        }
        if let lossLimit = newDailyLossLimit {
            self.dailyRiskGuard = DailyRiskGuard(maxDailyLossAmount: lossLimit)
            appendLog(level: .info, message: "일일 최대 손실 한도 변경: -" + CurrencyFormatter.formatKRW(dailyRiskGuard.maxDailyLossAmount))
        }
        if let preventMargin = preventMarginTrading {
            self.cashOrderGuard = CashOrderGuard(preventMarginTrading: preventMargin)
            appendLog(level: .info, message: "미수 매매 설정 변경: " + (preventMargin ? "미수 차단 (현금 100% 한도 내)" : "미수 허용 (계좌 증거금률 적용)"))
        }
    }
    
    /// WebSocket 실시간 주문체결(00)·잔고(04) 통보 수신 시 REST API 호출 없이 즉시 계좌 잔고 및 보유종목을 동기화하는 메서드
    private func handleExecutionNotice(_ notice: OrderExecutionNotice) async {
        hasReceivedLiveExecutionNotice = true
        if !notice.stockName.isEmpty {
            nameResolver.registerKnownNames([notice.symbol: notice.stockName])
        }
        
        var updatedHoldings = accountSummary.holdings
        let currentPrice = pendingLivePriceBuffer[notice.symbol]
        ?? liveMetricsMap[notice.symbol]?.currentPrice
        ?? (notice.filledPrice > 0 ? notice.filledPrice : 0)
        
        if let exactQty = notice.holdingQuantity {
            if exactQty > 0 {
                let existing = updatedHoldings.first { $0.symbol == notice.symbol }
                let resolvedAvg = (notice.averageBuyPrice ?? 0) > 0
                ? notice.averageBuyPrice!
                : (existing?.averageBuyPrice ?? (notice.filledPrice > 0 ? notice.filledPrice : currentPrice))
                let resolvedCur = currentPrice > 0 ? currentPrice : resolvedAvg
                let pos = HoldingPosition(
                    symbol: notice.symbol,
                    symbolName: nameResolver.displayName(for: notice.symbol),
                    quantity: exactQty,
                    averageBuyPrice: resolvedAvg,
                    currentPrice: resolvedCur
                )
                if let idx = updatedHoldings.firstIndex(where: { $0.symbol == notice.symbol }) {
                    updatedHoldings[idx] = pos
                } else {
                    updatedHoldings.append(pos)
                }
                await strategyEngine.recordEntryFill(symbol: notice.symbol, filledPrice: resolvedAvg)
            } else {
                updatedHoldings.removeAll { $0.symbol == notice.symbol }
            }
        }
        
        let updatedDeposit = notice.availableDeposit ?? accountSummary.depositAmount
        self.accountSummary = AccountSummary(
            depositAmount: updatedDeposit,
            totalPurchaseAmount: updatedHoldings.reduce(0) { $0 + $1.totalPurchaseAmount },
            totalEvaluationAmount: updatedHoldings.reduce(0) { $0 + $1.totalEvaluationAmount },
            totalProfitLossAmount: updatedHoldings.reduce(0) { $0 + $1.profitLossAmount },
            totalProfitLossRate: accountSummary.totalProfitLossRate,
            holdings: updatedHoldings
        )
        await stateActor.syncHoldings(from: updatedHoldings)
        
        if notice.noticeType == "00", notice.filledQuantity > 0 {
            let sideText = notice.side == .sell ? "매도" : "매수"
            let qtyText = CurrencyFormatter.formatDecimal(notice.filledQuantity)
            let priceText = CurrencyFormatter.formatKRW(notice.filledPrice)
            appendLog(
                level: .info,
                symbol: notice.symbol,
                message: "⚡️ [WS 체결통보(00)] " + sideText + " " + qtyText + "주 @ " + priceText + " (잔고 즉시 반영)"
            )
        }
    }
    // [AutoTradingCoordinator.swift - 블럭 5/8]
        /// 주문 체결 성공 직후 잔고조회 REST API(kt00004)를 중복 호출하지 않고 로컬 잔고·예수금을 즉시 낙관적 갱신하는 헬퍼 메서드
        private func syncAfterOrderExecution(
            symbol: String,
            side: OrderRequest.Side,
            quantity: Int,
            filledPrice: Int,
            isMakerLimitOrder: Bool = true
        ) async {
            if minuteChartClient == nil || !hasReceivedLiveExecutionNotice {
                await refreshAccountSummary()
                return
            }
            
            var updatedHoldings = accountSummary.holdings
            let costRate = resolveEffectiveCostRate(isMakerLimitOrder: isMakerLimitOrder)
            var nextDeposit = accountSummary.depositAmount
            
            if side == .buy {
                let grossBuy = filledPrice * quantity
                nextDeposit = max(0, nextDeposit - grossBuy)
                if let idx = updatedHoldings.firstIndex(where: { $0.symbol == symbol }) {
                    let prev = updatedHoldings[idx]
                    let newQty = prev.quantity + quantity
                    let newAvg = ((prev.averageBuyPrice * prev.quantity) + grossBuy) / max(1, newQty)
                    updatedHoldings[idx] = HoldingPosition(
                        symbol: symbol,
                        symbolName: prev.symbolName,
                        quantity: newQty,
                        averageBuyPrice: newAvg,
                        currentPrice: filledPrice
                    )
                } else {
                    updatedHoldings.append(
                        HoldingPosition(
                            symbol: symbol,
                            symbolName: nameResolver.displayName(for: symbol),
                            quantity: quantity,
                            averageBuyPrice: filledPrice,
                            currentPrice: filledPrice
                        )
                    )
                }
            } else {
                let grossSell = filledPrice * quantity
                let netProceeds = grossSell - Int(Double(grossSell) * costRate)
                nextDeposit += netProceeds
                if let idx = updatedHoldings.firstIndex(where: { $0.symbol == symbol }) {
                    let prev = updatedHoldings[idx]
                    let remQty = max(0, prev.quantity - quantity)
                    if remQty > 0 {
                        updatedHoldings[idx] = HoldingPosition(
                            symbol: symbol,
                            symbolName: prev.symbolName,
                            quantity: remQty,
                            averageBuyPrice: prev.averageBuyPrice,
                            currentPrice: filledPrice
                        )
                    } else {
                        updatedHoldings.remove(at: idx)
                    }
                }
            }
            
            self.accountSummary = AccountSummary(
                depositAmount: nextDeposit,
                totalPurchaseAmount: updatedHoldings.reduce(0) { $0 + $1.totalPurchaseAmount },
                totalEvaluationAmount: updatedHoldings.reduce(0) { $0 + $1.totalEvaluationAmount },
                totalProfitLossAmount: updatedHoldings.reduce(0) { $0 + $1.profitLossAmount },
                totalProfitLossRate: accountSummary.totalProfitLossRate,
                holdings: updatedHoldings
            )
            await stateActor.syncHoldings(from: updatedHoldings)
        }
        
        /// 거래소 옵션 및 NXT 프리마켓·애프터마켓 사전 검증을 반영하여 안전한 OrderRequest를 조립하는 상위 계층 헬퍼 메서드
        private func buildSafeOrderRequest(
            symbol: String,
            side: OrderRequest.Side,
            orderType: OrderRequest.OrderType,
            quantity: Int,
            price: Int
        ) async -> OrderRequest? {
            let sysSettings = SystemSettingsStore.current
            let inNXTExtendedSession = isCurrentlyNXTExtendedSessionWindow()
            
            if side == .buy && (sysSettings.exchangeOption == .nxt || inNXTExtendedSession) {
                let nxtSupported = await LocalStockMasterDatabase.shared.isNXTEnabled(for: symbol)
                if !nxtSupported {
                    appendLog(
                        level: .warning,
                        symbol: symbol,
                        message: "[NXT 안전가드] 넥스트레이드(NXT) 미지원 종목(nxtEnable != Y)이므로 주문이 차단되었습니다."
                    )
                    return nil
                }
            }
            
            return OrderRequest(
                symbol: symbol,
                side: side,
                orderType: orderType,
                quantity: quantity,
                price: price,
                exchangeOption: sysSettings.exchangeOption,
                forceLimitOrder: inNXTExtendedSession
            )
        }
        
        /// 현재 시각이 NXT 프리마켓(08:00~08:50) 또는 애프터마켓(15:40~20:00) 시간대인지 판별하는 헬퍼 메서드
        private func isCurrentlyNXTExtendedSessionWindow() -> Bool {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = seoulTimeZone
            let comps = calendar.dateComponents([.hour, .minute], from: Date())
            let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
            let isPreMarket = minutes >= (8 * 60) && minutes < (8 * 60 + 50)
            let isAfterMarket = minutes >= (15 * 60 + 40) && minutes < (20 * 60)
            return isPreMarket || isAfterMarket
        }
        
        /// 현재 설정된 거래소(KRX/NXT/SOR)와 주문 방식(지정가 Maker vs 시장가 Taker)에 맞는 실제 왕복 거래비용률을 반환하는 헬퍼 메서드
        private func resolveEffectiveCostRate(isMakerLimitOrder: Bool) -> Double {
            let sys = SystemSettingsStore.current
            return TradeCostCalculator.effectiveRoundTripCostRate(
                exchange: sys.exchangeOption,
                isMakerLimitOrder: isMakerLimitOrder,
                krxPercent: sys.roundTripCostPercent,
                nxtMakerPercent: sys.nxtMakerRoundTripCostPercent,
                nxtTakerPercent: sys.nxtTakerRoundTripCostPercent
            )
        }
    // [AutoTradingCoordinator.swift - 블럭 6/8]
        /// 개별 종목 카드에서 지정가 또는 시장가 수동 매수·매도 주문을 즉시 실행하는 메서드
        func placeManualOrder(
            symbol: String,
            side: OrderRequest.Side,
            orderType: OrderRequest.OrderType,
            quantity: Int,
            price: Int
        ) async {
            guard quantity > 0 else {
                appendLog(level: .warning, symbol: symbol, message: "수동 주문 거부: 주문 수량은 1주 이상이어야 합니다.")
                return
            }
            
            let currentPrice = pendingLivePriceBuffer[symbol] ?? liveMetricsMap[symbol]?.currentPrice ?? price
            let effectivePrice = (orderType == .market) ? currentPrice : price
            guard effectivePrice > 0 else {
                appendLog(level: .warning, symbol: symbol, message: "수동 주문 거부: 유효한 주문 단가가 없습니다.")
                return
            }
            
            let holdings = await stateActor.getAllHoldings()
            let currentQty = holdings[symbol] ?? 0
            
            if side == .buy {
                if cashOrderGuard.preventMarginTrading {
                    let requiredAmount = effectivePrice * quantity
                    if requiredAmount > accountSummary.depositAmount {
                        let reqText = CurrencyFormatter.formatKRW(requiredAmount)
                        let depText = CurrencyFormatter.formatKRW(accountSummary.depositAmount)
                        appendLog(level: .warning, symbol: symbol, message: "수동 매수 거부 (미수차단): 주문금액 " + reqText + " > 주문가능 예수금 " + depText)
                        return
                    }
                }
            } else {
                guard currentQty >= quantity else {
                    appendLog(level: .warning, symbol: symbol, message: "수동 매도 거부: 매도 가능 보유수량(" + CurrencyFormatter.formatDecimal(currentQty) + "주) 부족")
                    return
                }
            }
            
            guard let request = await buildSafeOrderRequest(
                symbol: symbol,
                side: side,
                orderType: orderType,
                quantity: quantity,
                price: orderType == .market ? currentPrice : price
            ) else {
                return
            }
            
            await stateActor.lockSymbol(symbol)
            let isMakerLimit = (orderType == .limit || request.forceLimitOrder)
            let typeTag = orderType == .market ? "시장가" : "지정가"
            let sideTag = side == .buy ? "매수" : "매도"
            let reasonText = "수동 주문 (" + typeTag + ")"
            let candleTime = resolveChartCandleTimestamp(for: symbol)
            let qtyStr = CurrencyFormatter.formatDecimal(quantity)
            let priceStr = CurrencyFormatter.formatKRW(effectivePrice)
            
            appendLog(
                level: .trade,
                symbol: symbol,
                message: "📤 수동 " + sideTag + " 주문 전송 (" + typeTag + " " + qtyStr + "주 @ " + priceStr + ", " + request.exchangeOption.rawValue + ")"
            )
            
            do {
                let result = try await orderExecutor.placeOrder(request)
                if result.isSuccess {
                    let filledPrice = result.executedPrice > 0 ? result.executedPrice : effectivePrice
                    let stockTitle = nameResolver.displayName(for: symbol)
                    let priceText = CurrencyFormatter.formatKRW(filledPrice)
                    let qtyText = CurrencyFormatter.formatDecimal(quantity)
                    
                    if side == .buy {
                        let updatedQty = currentQty + quantity
                        await stateActor.unlockSymbol(symbol, updatedQuantity: updatedQty)
                        await strategyEngine.recordEntryFill(symbol: symbol, filledPrice: filledPrice)
                        
                        let record = TradeExecutionRecord(
                            chartCandleTimestamp: candleTime,
                            symbol: symbol,
                            stockName: stockTitle,
                            side: .buy,
                            quantity: quantity,
                            price: filledPrice,
                            reason: reasonText
                        )
                        executionRecords.append(record)
                        appendLog(level: .trade, symbol: symbol, message: "👆 수동 매수 체결 (" + typeTag + " " + qtyText + "주 @ " + priceText + ")")
                        TradeNotificationService.shared.notify(
                            category: .buyExecuted,
                            title: "📈 수동 매수 체결: " + stockTitle,
                            body: typeTag + " " + qtyText + "주 @ " + priceText
                        )
                    } else {
                        let avgBuyPrice = accountSummary.holdings.first { $0.symbol == symbol }?.averageBuyPrice ?? filledPrice
                        let updatedQty = max(0, currentQty - quantity)
                        await stateActor.unlockSymbol(symbol, updatedQuantity: updatedQty)
                        
                        let netPnL = recordSellExecution(
                            symbol: symbol,
                            quantity: quantity,
                            sellPrice: filledPrice,
                            avgBuyPrice: avgBuyPrice,
                            isMakerLimitOrder: isMakerLimit,
                            reason: reasonText,
                            chartCandleTimestamp: candleTime
                        )
                        let pnlText = CurrencyFormatter.formatSignedKRW(netPnL)
                        appendLog(level: .trade, symbol: symbol, message: "👆 수동 매도 체결 (" + typeTag + " " + qtyText + "주 @ " + priceText + ", 세후 " + pnlText + ")")
                        TradeNotificationService.shared.notify(
                            category: netPnL >= 0 ? .sellProfitExecuted : .sellLossExecuted,
                            title: netPnL >= 0 ? "💰 수동 매도 익절: " + stockTitle : "📉 수동 매도 청산: " + stockTitle,
                            body: typeTag + " " + qtyText + "주 @ " + priceText + " · 세후손익 " + pnlText
                        )
                    }
                    await syncAfterOrderExecution(
                        symbol: symbol,
                        side: side,
                        quantity: quantity,
                        filledPrice: filledPrice,
                        isMakerLimitOrder: isMakerLimit
                    )
                    if side == .sell {
                        await evaluateDailyLossLimitAfterTrade()
                    }
                } else {
                    await stateActor.unlockSymbol(symbol)
                    appendLog(level: .error, symbol: symbol, message: "수동 주문 거부: " + result.message)
                }
            } catch {
                await stateActor.unlockSymbol(symbol)
                appendLog(level: .error, symbol: symbol, message: "수동 주문 오류: " + error.localizedDescription)
            }
        }
        
        /// 현재 보유 중인 모든 포지션을 시장가 일괄 매도 청산하는 메서드
        func liquidateAllPositions() async {
            appendLog(level: .warning, message: "보유 종목 일괄 시장가 청산 시작")
            let holdings = await stateActor.getAllHoldings()
            let exchangeOpt = SystemSettingsStore.current.exchangeOption
            
            for (symbol, quantity) in holdings where quantity > 0 {
                guard await stateActor.canExecuteOrder(for: symbol) else { continue }
                await stateActor.lockSymbol(symbol)
                
                let existingHolding = accountSummary.holdings.first { $0.symbol == symbol }
                let avgBuyPrice = existingHolding?.averageBuyPrice ?? 0
                let estSellPrice = existingHolding?.currentPrice ?? avgBuyPrice
                let candleTime = resolveChartCandleTimestamp(for: symbol)
                
                let request = OrderRequest(
                    symbol: symbol,
                    side: .sell,
                    orderType: .market,
                    quantity: quantity,
                    price: 0,
                    exchangeOption: exchangeOpt
                )
                
                appendLog(
                    level: .trade,
                    symbol: symbol,
                    message: "📤 일괄 청산 매도 주문 전송 (시장가 " + CurrencyFormatter.formatDecimal(quantity) + "주, " + exchangeOpt.rawValue + ")"
                )
                
                do {
                    let result = try await orderExecutor.placeOrder(request)
                    if result.isSuccess {
                        await stateActor.unlockSymbol(symbol, updatedQuantity: 0)
                        recordSellExecution(
                            symbol: symbol,
                            quantity: quantity,
                            sellPrice: estSellPrice,
                            avgBuyPrice: avgBuyPrice,
                            isMakerLimitOrder: false,
                            reason: "일괄 시장가 청산",
                            chartCandleTimestamp: candleTime
                        )
                        await syncAfterOrderExecution(
                            symbol: symbol,
                            side: .sell,
                            quantity: quantity,
                            filledPrice: estSellPrice,
                            isMakerLimitOrder: false
                        )
                        appendLog(level: .trade, symbol: symbol, message: "일괄 청산 주문 완료 (" + CurrencyFormatter.formatDecimal(quantity) + "주)")
                    } else {
                        await stateActor.unlockSymbol(symbol)
                        appendLog(level: .error, symbol: symbol, message: "일괄 청산 실패: " + result.message)
                    }
                } catch {
                    await stateActor.unlockSymbol(symbol)
                    appendLog(level: .error, symbol: symbol, message: "일괄 청산 통신 오류: " + error.localizedDescription)
                }
            }
        }
    // [AutoTradingCoordinator.swift - 블럭 7/8]
        /// 실시간 틱을 전략 엔진으로 전달해 시그널을 산출하고 80ms 배치 버퍼 적재·정규장 종가 기록 및 자동매매 주문을 실행하는 메서드
        private func handleIncomingTick(_ tick: MarketTickSnapshot) async {
            // 1. 전략 판단 및 주문 실행은 0ms 지연으로 즉시 처리
            let outcome = await strategyEngine.processIncomingTickWithMetrics(tick)
            
            // 2. UI 갱신용 현재가와 지표는 80ms 배치 버퍼에 적재하되, 실제 체결(0B, volume > 0) 스냅샷이 직후 0D 호가 단독 갱신에 덮어쓰이지 않도록 보호
            let isRealTradeTick = tick.volume > 0
            if isRealTradeTick || pendingLivePriceBuffer[tick.symbol] == nil {
                pendingLivePriceBuffer[tick.symbol] = tick.currentPrice
            }
            latestTickTimestampMap[tick.symbol] = tick.timestamp
            
            if isRealTradeTick, !isAfterRegularMarketClose(at: tick.timestamp), tick.currentPrice > 0 {
                regularClosePriceMap[tick.symbol] = tick.currentPrice
            }
            
            if let updatedMetrics = outcome.metrics {
                if isRealTradeTick {
                    pendingTradePrioritySymbols.insert(tick.symbol)
                    pendingMetricsBuffer[tick.symbol] = updatedMetrics
                } else if !pendingTradePrioritySymbols.contains(tick.symbol) {
                    pendingMetricsBuffer[tick.symbol] = updatedMetrics
                }
            }
            
            // 3. 분봉 캔들 스냅샷은 종목당 1.5초 간격으로만 갱신
            let now = Date()
            if let lastCandleTime = lastCandleSyncTime[tick.symbol] {
                if now.timeIntervalSince(lastCandleTime) >= 1.5 {
                    lastCandleSyncTime[tick.symbol] = now
                    liveCandlesMap[tick.symbol] = await strategyEngine.getCandleSnapshot(for: tick.symbol)
                }
            } else {
                lastCandleSyncTime[tick.symbol] = now
                liveCandlesMap[tick.symbol] = await strategyEngine.getCandleSnapshot(for: tick.symbol)
            }
            
            guard isAutoTradingEnabled, scheduler.isMarketOpen, !isDailyLossLimitTriggered else {
                return
            }
            
            switch outcome.signal {
            case .hold:
                break
            case .buy(let symbol, let price, let reason):
                guard !mutedSymbols.contains(symbol) else { return }
                if let blockReason = nameResolver.autoTradeBlockReason(for: symbol) {
                    if !loggedRestrictedSymbols.contains(symbol) {
                        loggedRestrictedSymbols.insert(symbol)
                        appendLog(level: .warning, symbol: symbol, message: "🛡️ 매수 시그널 자동 차단 (" + blockReason + ")")
                    }
                    return
                }
                if isBlockedByMarketCrashGuard(symbol: symbol) {
                    return
                }
                appendLog(level: .signal, symbol: symbol, message: "매수 시그널 포착: " + reason)
                await executeBuySignal(symbol: symbol, price: price, reason: reason, tickTimestamp: tick.timestamp)
            case .sell(let symbol, let price, let reason):
                appendLog(level: .signal, symbol: symbol, message: "매도 시그널 포착: " + reason)
                await executeSellSignal(symbol: symbol, price: price, reason: reason, tickTimestamp: tick.timestamp)
            }
        }
        
        /// 종목이 속한 시장(코스피/코스닥)이 '급락 경계' 국면인지 확인하고, 차단 시 60초 간격으로 1회 경고 로그를 남기는 헬퍼 메서드
        private func isBlockedByMarketCrashGuard(symbol: String) -> Bool {
            guard let svc = indexService else { return false }
            let meta = nameResolver.metadata(for: symbol)
            let marketHint = (meta?.marketName ?? "") + " " + (meta?.marketType ?? "")
            let scores = liveMetricsMap.values.map { $0.sentimentScore }
            let avgSentiment = scores.isEmpty ? nil : (scores.reduce(0, +) / scores.count)
            
            let check = svc.isMarketCrashGuardTriggered(
                marketHint: marketHint,
                basketAverageSentiment: avgSentiment
            )
            guard check.blocked else { return false }
            
            let now = Date()
            if let lastTime = lastMarketCrashLogTime[symbol], now.timeIntervalSince(lastTime) < 60.0 {
                return true
            }
            lastMarketCrashLogTime[symbol] = now
            let pctText = String(format: "%+.2f%%", check.changePercent)
            appendLog(
                level: .warning,
                symbol: symbol,
                message: "🛡️ [" + check.marketLabel + " 급락 경계(" + pctText + ")] 하락장 보호 가드로 신규 매수 진입 자동 보류"
            )
            return true
        }
        
        /// 검증된 매수 시그널에 대해 미수차단·위험종목·시장급락 가드를 거쳐 지정가 매수 주문을 실행하는 메서드
        private func executeBuySignal(symbol: String, price: Int, reason: String, tickTimestamp: Date) async {
            guard price > 0, isAutoTradingEnabled, !isDailyLossLimitTriggered, !mutedSymbols.contains(symbol) else { return }
            
            if let blockReason = nameResolver.autoTradeBlockReason(for: symbol) {
                if !loggedRestrictedSymbols.contains(symbol) {
                    loggedRestrictedSymbols.insert(symbol)
                    appendLog(level: .warning, symbol: symbol, message: "🛡️ 위험/스팩 종목 자동 매수 차단 (" + blockReason + ")")
                }
                return
            }
            
            if isBlockedByMarketCrashGuard(symbol: symbol) {
                return
            }
            
            let evaluation = cashOrderGuard.calculateSafeBuyQuantity(
                orderPrice: price,
                maxBudgetPerSymbol: maxBudgetPerSymbol,
                availableDeposit: accountSummary.depositAmount
            )
            
            guard evaluation.quantity > 0 else {
                if let rejection = evaluation.rejectionReason {
                    appendLog(level: .warning, symbol: symbol, message: rejection)
                }
                return
            }
            
            let quantity = evaluation.quantity
            guard let request = await buildSafeOrderRequest(
                symbol: symbol,
                side: .buy,
                orderType: .limit,
                quantity: quantity,
                price: price
            ) else {
                return
            }
            
            guard await stateActor.canExecuteOrder(for: symbol) else { return }
            await stateActor.lockSymbol(symbol)
            
            let priceText = CurrencyFormatter.formatKRW(price)
            let qtyText = CurrencyFormatter.formatDecimal(quantity)
            appendLog(
                level: .trade,
                symbol: symbol,
                message: "📤 매수 주문 전송 (지정가 " + qtyText + "주 @ " + priceText + ", " + request.exchangeOption.rawValue + ")"
            )
            
            do {
                let result = try await orderExecutor.placeOrder(request)
                if result.isSuccess {
                    await stateActor.unlockSymbol(symbol, updatedQuantity: quantity)
                    await strategyEngine.recordEntryFill(symbol: symbol, filledPrice: price)
                    
                    let stockTitle = nameResolver.displayName(for: symbol)
                    let record = TradeExecutionRecord(
                        chartCandleTimestamp: tickTimestamp,
                        symbol: symbol,
                        stockName: stockTitle,
                        side: .buy,
                        quantity: quantity,
                        price: price,
                        reason: reason
                    )
                    executionRecords.append(record)
                    
                    appendLog(level: .trade, symbol: symbol, message: "매수 주문 체결 성공 (" + qtyText + "주 @ " + priceText + ")")
                    TradeNotificationService.shared.notify(
                        category: .buyExecuted,
                        title: "📈 매수 체결: " + stockTitle,
                        body: qtyText + "주 @ " + priceText + " (" + reason + ")"
                    )
                    await syncAfterOrderExecution(
                        symbol: symbol,
                        side: .buy,
                        quantity: quantity,
                        filledPrice: price,
                        isMakerLimitOrder: true
                    )
                } else {
                    await stateActor.unlockSymbol(symbol)
                    appendLog(level: .error, symbol: symbol, message: "매수 주문 거부: " + result.message)
                }
            } catch {
                await stateActor.unlockSymbol(symbol)
                appendLog(level: .error, symbol: symbol, message: "매수 주문 오류: " + error.localizedDescription)
            }
        }
    // [AutoTradingCoordinator.swift - 블럭 8/8]
        /// 검증된 매도 시그널에 대해 지정가 청산 주문을 실행하고 세후 손익 및 일일 손실한도를 평가하는 메서드
        private func executeSellSignal(symbol: String, price: Int, reason: String, tickTimestamp: Date) async {
            let holdings = await stateActor.getAllHoldings()
            guard let currentQty = holdings[symbol], currentQty > 0 else { return }
            guard await stateActor.canExecuteOrder(for: symbol) else { return }
            
            guard let request = await buildSafeOrderRequest(
                symbol: symbol,
                side: .sell,
                orderType: .limit,
                quantity: currentQty,
                price: price
            ) else {
                return
            }
            
            let avgBuyPrice = accountSummary.holdings.first { $0.symbol == symbol }?.averageBuyPrice ?? price
            await stateActor.lockSymbol(symbol)
            
            let priceText = CurrencyFormatter.formatKRW(price)
            let qtyText = CurrencyFormatter.formatDecimal(currentQty)
            appendLog(
                level: .trade,
                symbol: symbol,
                message: "📤 매도 주문 전송 (지정가 " + qtyText + "주 @ " + priceText + ", " + request.exchangeOption.rawValue + ")"
            )
            
            do {
                let result = try await orderExecutor.placeOrder(request)
                if result.isSuccess {
                    await stateActor.unlockSymbol(symbol, updatedQuantity: 0)
                    let netPnL = recordSellExecution(
                        symbol: symbol,
                        quantity: currentQty,
                        sellPrice: price,
                        avgBuyPrice: avgBuyPrice,
                        isMakerLimitOrder: true,
                        reason: reason,
                        chartCandleTimestamp: tickTimestamp
                    )
                    let stockTitle = nameResolver.displayName(for: symbol)
                    let pnlText = CurrencyFormatter.formatSignedKRW(netPnL)
                    appendLog(level: .trade, symbol: symbol, message: "매도 주문 체결 성공 (" + qtyText + "주 @ " + priceText + ", 세후 " + pnlText + ")")
                    TradeNotificationService.shared.notify(
                        category: netPnL >= 0 ? .sellProfitExecuted : .sellLossExecuted,
                        title: netPnL >= 0 ? "💰 익절 매도 체결: " + stockTitle : "📉 손절/청산 체결: " + stockTitle,
                        body: qtyText + "주 @ " + priceText + " · 세후손익 " + pnlText
                    )
                    await syncAfterOrderExecution(
                        symbol: symbol,
                        side: .sell,
                        quantity: currentQty,
                        filledPrice: price,
                        isMakerLimitOrder: true
                    )
                    await evaluateDailyLossLimitAfterTrade()
                } else {
                    await stateActor.unlockSymbol(symbol)
                    appendLog(level: .error, symbol: symbol, message: "매도 주문 거부: " + result.message)
                }
            } catch {
                await stateActor.unlockSymbol(symbol)
                appendLog(level: .error, symbol: symbol, message: "매도 주문 오류: " + error.localizedDescription)
            }
        }
        
        /// 체결 직후 당일 누적 세후 실현손익이 일일 최대 손실 한도를 초과했는지 평가하는 헬퍼 메서드
        private func evaluateDailyLossLimitAfterTrade() async {
            guard !isDailyLossLimitTriggered else { return }
            let cumulativePnL = TradePerformanceSummary.calculate(from: executionRecords).totalRealizedPnL
            if dailyRiskGuard.isLossLimitBreached(cumulativeRealizedPnL: cumulativePnL) {
                isDailyLossLimitTriggered = true
                let cumText = CurrencyFormatter.formatSignedKRW(cumulativePnL)
                let limitText = CurrencyFormatter.formatKRW(dailyRiskGuard.maxDailyLossAmount)
                appendLog(
                    level: .error,
                    message: "일일 최대 손실 한도 도달(누적 " + cumText + " / 한도 -" + limitText + ") - 잔여 포지션 청산 및 자동 정지 발동"
                )
                TradeNotificationService.shared.notify(
                    category: .emergencyOrRiskBreach,
                    title: "🛑 일일 최대 손실 한도 도달 자동 정지",
                    body: "당일 누적 손실 " + cumText + " 도달로 전량 청산 및 매매가 차단되었습니다."
                )
                await liquidateAllPositions()
                await triggerEmergencyStop(
                    reason: "일일 최대 손실 한도 초과 (누적 " + cumText + " / 한도 -" + limitText + ")"
                )
            }
        }
        
        /// 매매 기록 생성 시 캔들 마커 위치 일치를 위해 해당 종목의 최신 틱 시각을 반환하는 헬퍼 메서드
        private func resolveChartCandleTimestamp(for symbol: String) -> Date? {
            return latestTickTimestampMap[symbol] ?? liveMetricsMap[symbol]?.lastUpdated
        }
        
        /// 매도 체결 건의 세후 실현손익과 수익률을 계산하여 당일 매매 기록 배열에 추가하는 헬퍼 메서드
        @discardableResult
        private func recordSellExecution(
            symbol: String,
            quantity: Int,
            sellPrice: Int,
            avgBuyPrice: Int,
            isMakerLimitOrder: Bool,
            reason: String,
            chartCandleTimestamp: Date? = nil
        ) -> Int {
            let costRate = resolveEffectiveCostRate(isMakerLimitOrder: isMakerLimitOrder)
            let grossBuy = avgBuyPrice * quantity
            let grossSell = sellPrice * quantity
            let estimatedCost = Int(Double(grossSell) * costRate)
            let netPnL = (grossSell - grossBuy) - estimatedCost
            let returnRate = grossBuy > 0 ? (Double(netPnL) / Double(grossBuy)) * 100.0 : 0.0
            let record = TradeExecutionRecord(
                chartCandleTimestamp: chartCandleTimestamp,
                symbol: symbol,
                stockName: nameResolver.displayName(for: symbol),
                side: .sell,
                quantity: quantity,
                price: sellPrice,
                entryAveragePrice: avgBuyPrice,
                realizedPnL: netPnL,
                realizedReturnRate: returnRate,
                reason: reason
            )
            executionRecords.append(record)
            return netPnL
        }
        
        /// 실시간 시스템 로그 배열에 항목을 추가하고 핵심 감사 로그는 SwiftData에 비동기 영구 저장하는 헬퍼 메서드
        private func appendLog(level: TradingLogEntry.Level, symbol: String? = nil, message: String) {
            let entry = TradingLogEntry(level: level, symbol: symbol, message: message)
            logs.insert(entry, at: 0)
            if logs.count > 500 {
                logs.removeLast(logs.count - 500)
            }
            
            if shouldPersistToAuditStore(level: level, message: message) {
                let resolvedStockName = symbol.map { nameResolver.displayName(for: $0) } ?? "-"
                let isSim = (minuteChartClient == nil)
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
        
        /// 주문·체결(.trade), 오류(.error) 및 긴급정지·손실한도·보호가드 등 핵심 경고(.warning)만 선별하는 판별 헬퍼 메서드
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
            case .info, .signal:
                return false
            }
        }
    }
