// ============================================================================
// 파일명: AutoTradingCoordinator.swift
// 설명: 4개 전담 객체(JournalService · FeedProcessor · OrderOrchestrator · RiskGuardEvaluator)와 5대 WebSocket 스트림·생존 워치독을 연결하는 경량 최상위 조율자
// 변경이력:
// 1. 2026-12-26 12:43, 실시간 시세 스트림 및 자동매매 주문 엔진 조율자 초기 구현
// 2. 2026-12-29 19:01, 키움 WebSocket 0s(장시작시간·사이드카) 실시간 스트림 및 단일 MarketScheduler 상태 통합
// 3. 2026-12-29 19:50, God Object 해소를 위해 로깅·시세버퍼·주문집행·리스크가드 4개 전담 객체로 책임 분리 리팩토링 및 0g 실시간 종목정보 스트림 연결
// 4. 2026-12-29 20:09, 주 스트림 및 4개 보조 스트림(00/04·0J·0g·0s) 수신 태스크 예기치 종료 감지(15초 주기 워치독) 및 자동 파이프라인 복구 추가
// 5. 2026-12-29 20:31, bindAllStreamConsumers에서 connectAndStream() 선행 초기화 후 4대 보조 스트림을 연결하도록 순서 교정
// 6. 2026-12-29 20:50, StreamConsumerCompletionTracker 세대 기반 정상 종료 감지 추가 및 시뮬레이션 모드(isSimulationMode) 불필요 워치독 복구 루프 방지
// 7. 2026-12-29 23:30, 실전 WS 체결통보(00) 매도 확정 시 일일 손실한도 콜백(setOnSellCompletedCallback) 연결 및 명시적 isSimulationMode 파라미터 지원
// 8. 2026-12-30 01:49, 실시간 틱 수신 시 호가 기반 미체결 지정가 매수 2호가 이탈 취소(kt10003) 및 손절 1호가 정정(kt10002) 평가 호출 연동
// 9. 2027-01-01 11:08, Copilot SDK (VS Code) - recordApiCallLog 파라미터 설명 추가
// 10. 2027-01-01 11:10, Copilot SDK (VS Code) - updateWatchlist 파라미터 설명 추가
// 11. 2027-01-01 11:10, Copilot SDK (VS Code) - 파라미터 설명에 데이터 타입 명시
// 12. 2027-01-01 11:13, Copilot SDK (VS Code) - 블럭 번호 주석 제거
// 13. 2027-01-02 12:42, Copilot, 주문 API 감사 여부를 로깅 서비스에 전달
// ============================================================================

import Foundation
import Combine

/// 실시간 스트림 소비자 태스크 종류 열거형
enum StreamConsumerKind: Hashable {
    case ticks
    case executionNotices
    case sectorIndices
    case referenceInfo
    case sessionNotices
}

/// 연결 세대(generation)별로 5대 스트림 소비 태스크의 정상·조기 종료 여부를 추적하는 구조체
struct StreamConsumerCompletionTracker {
    private(set) var generation: UInt64 = 0
    private(set) var completedConsumers: Set<StreamConsumerKind> = []
    
    mutating func beginGeneration() -> UInt64 {
        generation &+= 1
        completedConsumers.removeAll()
        return generation
    }
    
    mutating func markCompleted(_ consumer: StreamConsumerKind, generation: UInt64) {
        guard generation == self.generation else { return }
        completedConsumers.insert(consumer)
    }
    
    var hasCompletedConsumer: Bool {
        !completedConsumers.isEmpty
    }
}

/// 실시간 시세·체결통보·업종지수·종목정보(0g)·장시작시간(0s) 스트림과 4개 전담 서비스를 연결하는 경량 최상위 조율자 클래스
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
    
    var isRunning: Bool { isStreaming || isAutoTradingEnabled }
    var currentMaxBudgetPerSymbol: Int { maxBudgetPerSymbol }
    var isAfterRegularMarketSession: Bool { scheduler.isAfterRegularCloseOrClosed }
    
    let nameResolver: StockNameResolver
    let journalService: TradingJournalAndAuditService
    let feedProcessor: MarketFeedBatchProcessor
    let orderOrchestrator: OrderExecutionOrchestrator
    
    private let marketStream: MarketStreamProtocol
    private let strategyEngine: BasketStrategyEngine
    private let stateActor: TradingStateActor
    private let scheduler: MarketScheduler
    private let isSimulationMode: Bool
    
    private weak var indexService: MarketOverviewIndexService?
    private var streamTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var sectorTask: Task<Void, Never>?
    private var referenceInfoTask: Task<Void, Never>?
    private var sessionNoticeTask: Task<Void, Never>?
    private var streamHealthWatchdogTask: Task<Void, Never>?
    private var activeWatchlistSnapshot: [String] = .init()
    private var streamConsumerCompletionTracker = StreamConsumerCompletionTracker()
    
    private var maxBudgetPerSymbol: Int
    private var loggedRestrictedSymbols: Set<String> = .init()
    private var lastLoggedSessionOpCode: String?
    /// 기존 AppDependencyContainer 시그니처와 100% 호환되며 내부적으로 4개 전담 객체를 조립·바인딩하는 생성자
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
        maxBudgetPerSymbol: Int = 1_000_000,
        isSimulationMode: Bool? = nil
    ) {
        let isSim = isSimulationMode ?? (minuteChartClient == nil)
        let journal = TradingJournalAndAuditService(
            nameResolver: nameResolver,
            journalExporter: journalExporter,
            isSimulationMode: isSim
        )
        let feed = MarketFeedBatchProcessor(
            strategyEngine: strategyEngine,
            minuteChartClient: minuteChartClient,
            nameResolver: nameResolver
        )
        let orchestrator = OrderExecutionOrchestrator(
            orderExecutor: orderExecutor,
            accountClient: accountClient,
            strategyEngine: strategyEngine,
            stateActor: stateActor,
            nameResolver: nameResolver,
            journalService: journal,
            feedProcessor: feed,
            scheduler: scheduler,
            isSimulationMode: isSim
        )
        
        self.marketStream = marketStream
        self.strategyEngine = strategyEngine
        self.nameResolver = nameResolver
        self.stateActor = stateActor
        self.scheduler = scheduler
        self.isSimulationMode = isSim
        self.maxBudgetPerSymbol = maxBudgetPerSymbol
        self.journalService = journal
        self.feedProcessor = feed
        self.orderOrchestrator = orchestrator
        
        bindCollaboratorStates()
        orchestrator.setOnSellCompletedCallback { [weak self] in
            await self?.evaluateDailyLossLimitAfterTrade()
        }
        TradeNotificationService.shared.requestAuthorizationIfNeeded()
    }
    
    /// 하위 전담 객체들의 상태 변화를 상위 @Published 프로퍼티로 투명하게 전달하는 바인딩 헬퍼 메서드
    private func bindCollaboratorStates() {
        journalService.$logs
            .assign(to: &$logs)
        journalService.$executionRecords
            .assign(to: &$executionRecords)
        journalService.$lastExportedJournalURL
            .assign(to: &$lastExportedJournalURL)
        
        feedProcessor.$liveMetricsMap
            .assign(to: &$liveMetricsMap)
        feedProcessor.$liveCandlesMap
            .assign(to: &$liveCandlesMap)
        feedProcessor.$regularClosePriceMap
            .assign(to: &$regularClosePriceMap)
        
        orderOrchestrator.$accountSummary
            .assign(to: &$accountSummary)
        orderOrchestrator.$isRefreshingAccount
            .assign(to: &$isRefreshingAccount)
    }
    /// REST API 호출 로그를 감사 서비스에 위임하는 메서드
    /// - Parameters:
    ///   - symbol: `String`, 로그와 연결할 종목 코드.
    ///   - message: `String`, 기록할 API 호출 또는 응답 내용.
    ///   - isError: `Bool`, 오류 로그 여부.
    func recordApiCallLog(symbol: String, message: String, isError: Bool, persistToAudit: Bool = false) {
        journalService.recordApiCallLog(symbol: symbol, message: message, isError: isError, persistToAudit: persistToAudit)
    }
    
    /// WebSocket 수명주기 로그를 감사 서비스에 위임하는 메서드
    func recordWebSocketLifecycleLog(symbol: String?, message: String, isError: Bool) {
        journalService.recordWebSocketLifecycleLog(symbol: symbol, message: message, isError: isError)
    }
    
    /// 코스피·코스닥 시장 국면 연동을 위해 상위 MarketOverviewIndexService를 바인딩하는 메서드
    func bindIndexService(_ service: MarketOverviewIndexService) {
        self.indexService = service
    }
    
    /// 개별 종목의 신규 매수 일시 중지(뮤트) 상태를 토글하는 메서드
    func toggleMuteSymbol(_ symbol: String) {
        if mutedSymbols.contains(symbol) {
            mutedSymbols.remove(symbol)
            journalService.appendLog(level: .info, symbol: symbol, message: "매수 일시 중지(뮤트) 해제 - 신규 매수 진입 재개")
        } else {
            mutedSymbols.insert(symbol)
            journalService.appendLog(level: .warning, symbol: symbol, message: "매수 일시 중지(뮤트) 설정 - 시세 관찰만 유지하고 신규 매수 차단")
        }
    }
    
    /// 감시 바스켓 변경 시 WebSocket 무중단 구독 갱신을 즉시 실행하고 과거 분봉 워밍업을 백그라운드로 위임하는 메서드
    /// - Parameter watchlist: `[String]`, 실시간 감시 및 전략 평가 대상 종목 코드 목록.
    func updateWatchlist(_ watchlist: [String]) async {
        self.activeWatchlistSnapshot = watchlist
        let combinedSymbols = Array(Set(watchlist).union(orderOrchestrator.accountSummary.holdings.map { $0.symbol }))
        feedProcessor.pruneStaleSymbols(keeping: Set(combinedSymbols))
        await strategyEngine.updateWatchlist(combinedSymbols)
        
        let newlyAdded = combinedSymbols.filter { feedProcessor.liveMetricsMap[$0] == nil }
        if isStreaming {
            do {
                try await marketStream.subscribe(symbols: combinedSymbols)
                if !newlyAdded.isEmpty {
                    journalService.appendLog(level: .info, message: "바스켓 변경 반영 - 실시간 시세 무중단 구독 갱신 (" + String(combinedSymbols.count) + "개 종목)")
                }
            } catch {
                journalService.appendLog(level: .error, message: "바스켓 변경 시세 구독 실패: " + error.localizedDescription)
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
                journalService.appendLog(
                    level: .warning,
                    symbol: symbol,
                    message: "⚠️ 자동매매 진입 차단 대상 감지 (" + blockReason + ") - 시세 조회만 허용되며 신규 매수는 자동 차단됩니다."
                )
            }
        }
    }
    
    /// 계좌 평가현황 조회를 주문 오케스트레이터에 위임하는 메서드
    func refreshAccountSummary() async {
        await orderOrchestrator.refreshAccountSummary()
    }
    
    /// 당일 매매일지 CSV 내보내기를 감사 서비스에 위임하는 메서드
    func exportDailyJournal(isSimulation: Bool) async {
        await journalService.exportDailyJournal(isSimulation: isSimulation)
    }
    
    /// 마지막으로 저장된 매매일지 CSV 파일을 Finder에서 여는 메서드
    func revealLastJournalInFinder() {
        journalService.revealLastJournalInFinder()
    }
    /// 실시간 5대 스트림(시세·체결통보·업종지수·종목정보 0g·장시작시간 0s)을 개통하고 생존 감시 워치독과 백그라운드 동기화를 시작하는 메서드
    func startMarketStreaming(watchlist: [String]) async {
        guard !isStreaming else { return }
        isStreaming = true
        self.activeWatchlistSnapshot = watchlist
        
        let initialSymbols = Array(Set(watchlist).union(orderOrchestrator.accountSummary.holdings.map { $0.symbol }))
        await strategyEngine.updateWatchlist(initialSymbols)
        
        journalService.appendLog(level: .info, message: "실시간 시세·업종지수(0J)·종목정보(0g)·체결통보(00/04)·장시작(0s) 즉시 수신 시작 (" + String(initialSymbols.count) + "개 종목)")
        feedProcessor.startUIBatchFlushLoop { [weak self] priceBatch in
            guard let self = self else { return }
            for (symbol, price) in priceBatch {
                self.orderOrchestrator.accountSummary.updateLivePrice(symbol: symbol, newPrice: price)
            }
        }
        
        await bindAllStreamConsumers(symbols: initialSymbols)
        startStreamHealthWatchdog()
        
        Task { [weak self] in
            guard let self = self else { return }
            await self.refreshAccountSummary()
            let mergedSymbols = Array(Set(watchlist).union(self.orderOrchestrator.accountSummary.holdings.map { $0.symbol }))
            if mergedSymbols.count != initialSymbols.count {
                await self.strategyEngine.updateWatchlist(mergedSymbols)
                try? await self.marketStream.subscribe(symbols: mergedSymbols)
            }
            await self.warmupHistoricalCandles(for: mergedSymbols)
        }
    }
    
    /// connectAndStream() 선행 초기화 후 5대 실시간 스트림(0B/0D · 00/04 · 0J · 0g · 0s) 소비 루프를 순서대로 안전하게 연결하는 헬퍼 메서드
    private func bindAllStreamConsumers(symbols: [String]) async {
        let generation = streamConsumerCompletionTracker.beginGeneration()
        cancelAllConsumerTasks()
        
        let tickStream = await marketStream.connectAndStream()
        let noticeStream = await marketStream.executionNoticeStream()
        let sectorStream = await marketStream.sectorIndexStream()
        let refInfoStream = await marketStream.symbolReferenceInfoStream()
        let sessionStream = await marketStream.marketSessionNoticeStream()
        
        do {
            try await marketStream.subscribe(symbols: symbols)
        } catch {
            journalService.appendLog(level: .error, message: "관심종목 시세 구독 실패: " + error.localizedDescription)
        }
        
        noticeTask = Task { [weak self] in
            defer { self?.markStreamConsumerCompleted(.executionNotices, generation: generation) }
            for await notice in noticeStream {
                guard let self = self, !Task.isCancelled else { break }
                await self.orderOrchestrator.handleExecutionNotice(notice)
            }
        }
        
        sectorTask = Task { [weak self] in
            defer { self?.markStreamConsumerCompleted(.sectorIndices, generation: generation) }
            for await sectorTick in sectorStream {
                guard let self = self, !Task.isCancelled else { break }
                self.indexService?.applyRealtimeSectorTick(sectorTick)
            }
        }
        
        referenceInfoTask = Task { [weak self] in
            defer { self?.markStreamConsumerCompleted(.referenceInfo, generation: generation) }
            for await refTick in refInfoStream {
                guard let self = self, !Task.isCancelled else { break }
                self.feedProcessor.applySymbolReferenceInfo(refTick)
            }
        }
        
        sessionNoticeTask = Task { [weak self] in
            defer { self?.markStreamConsumerCompleted(.sessionNotices, generation: generation) }
            for await sessionNotice in sessionStream {
                guard let self = self, !Task.isCancelled else { break }
                await self.handleMarketSessionNotice(sessionNotice)
            }
        }
        
        streamTask = Task { [weak self] in
            defer { self?.markStreamConsumerCompleted(.ticks, generation: generation) }
            for await tick in tickStream {
                guard let self = self, !Task.isCancelled else { break }
                await self.handleIncomingTick(tick)
            }
        }
    }
    
    private func markStreamConsumerCompleted(_ consumer: StreamConsumerKind, generation: UInt64) {
        streamConsumerCompletionTracker.markCompleted(consumer, generation: generation)
    }
    
    /// 15초 주기로 주 스트림 및 4개 보조 스트림 수신 태스크 생존 여부를 감시하고 예기치 종료 시 자동 복구하는 워치독 메서드
    private func startStreamHealthWatchdog() {
        streamHealthWatchdogTask?.cancel()
        guard !isSimulationMode else { return }
        
        streamHealthWatchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard let self = self, !Task.isCancelled, self.isStreaming else { break }
                
                let anyTaskDead = self.streamConsumerCompletionTracker.hasCompletedConsumer
                || (self.streamTask == nil || self.streamTask?.isCancelled == true)
                || (self.noticeTask == nil || self.noticeTask?.isCancelled == true)
                || (self.sectorTask == nil || self.sectorTask?.isCancelled == true)
                || (self.referenceInfoTask == nil || self.referenceInfoTask?.isCancelled == true)
                || (self.sessionNoticeTask == nil || self.sessionNoticeTask?.isCancelled == true)
                
                if anyTaskDead {
                    self.journalService.appendLog(
                        level: .warning,
                        message: "🛡️ [스트림 생존 워치독] 보조/주 스트림 태스크 종료 감지 -> 5대 실시간 파이프라인 자동 복구 실행"
                    )
                    let recoverySymbols = Array(Set(self.activeWatchlistSnapshot).union(self.orderOrchestrator.accountSummary.holdings.map { $0.symbol }))
                    await self.bindAllStreamConsumers(symbols: recoverySymbols)
                }
            }
        }
    }
    
    /// 5개 스트림 수신 소비자 태스크를 일괄 취소·정리하는 내부 헬퍼 메서드
    private func cancelAllConsumerTasks() {
        streamTask?.cancel()
        streamTask = nil
        noticeTask?.cancel()
        noticeTask = nil
        sectorTask?.cancel()
        sectorTask = nil
        referenceInfoTask?.cancel()
        referenceInfoTask = nil
        sessionNoticeTask?.cancel()
        sessionNoticeTask = nil
    }
    
    /// 실시간 0s(장시작시간·사이드카) 이벤트 수신 시 스케줄러 상태 전환 및 정규장 종가 확정을 조율하는 메서드
    private func handleMarketSessionNotice(_ notice: MarketSessionNotice) async {
        await scheduler.applyRealtimeSessionNotice(notice)
        
        let code = notice.operationCode
        if code == "4" || code == "8" {
            feedProcessor.freezeRegularClosePrices()
        }
        
        let isSidecar = (code == "G" || code == "H" || code == "I" || code == "J" || code == "X" || code == "Y")
        if isSidecar || lastLoggedSessionOpCode != code {
            lastLoggedSessionOpCode = code
            let logLevel: TradingLogEntry.Level = (code == "G" || code == "I") ? .warning : .info
            journalService.appendLog(level: logLevel, message: "🕒 [WS 장운영(0s)] " + notice.displayDescription)
        }
    }
    
    /// 모든 실시간 스트림과 80ms 배치 플러시 루프 및 생존 워치독을 안전하게 종료하는 메서드
    func stopMarketStreaming() async {
        if isAutoTradingEnabled {
            await stopAutoTrading()
        }
        isStreaming = false
        streamHealthWatchdogTask?.cancel()
        streamHealthWatchdogTask = nil
        feedProcessor.stopUIBatchFlushLoop { [weak self] priceBatch in
            guard let self = self else { return }
            for (symbol, price) in priceBatch {
                self.orderOrchestrator.accountSummary.updateLivePrice(symbol: symbol, newPrice: price)
            }
        }
        cancelAllConsumerTasks()
        orderOrchestrator.resetSessionFlags()
        await marketStream.disconnect()
        journalService.appendLog(level: .info, message: "실시간 시세 수신 종료 완료")
    }
    
    /// 자동매매 엔진과 시장 운영 스케줄러 감시를 시작하는 메서드
    func startAutoTrading(watchlist: [String]) async {
        let currentPnL = TradePerformanceSummary.calculate(from: journalService.executionRecords).totalRealizedPnL
        if dailyRiskGuard.isLossLimitBreached(cumulativeRealizedPnL: currentPnL) {
            let limitText = CurrencyFormatter.formatKRW(dailyRiskGuard.maxDailyLossAmount)
            journalService.appendLog(level: .error, message: "일일 최대 손실 한도(-" + limitText + ") 초과 상태로 자동매매 시작이 차단되었습니다.")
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
        journalService.appendLog(level: .info, message: "자동매매 시작 (" + marginModeText + ", 일일 손실한도: -" + limitText + ")")
        
        scheduler.startMonitoring { [weak self] in
            await self?.liquidateAllPositions()
        }
    }
    
    /// 자동매매 주문만 중단하되 실시간 시세 수신은 유지하는 메서드
    func stopAutoTrading() async {
        guard isAutoTradingEnabled else { return }
        isAutoTradingEnabled = false
        scheduler.stopMonitoring()
        journalService.appendLog(level: .info, message: "자동매매 종료 완료 (실시간 시세 수신은 계속 유지됨)")
    }
    
    /// 자동매매와 실시간 시세 수신을 모두 중단하는 메서드
    func stopTrading() async {
        await stopAutoTrading()
        await stopMarketStreaming()
    }
    
    /// 과거 1분봉 워밍업을 피드 프로세서에 위임하는 메서드
    func warmupHistoricalCandles(for symbols: [String]) async {
        scheduler.evaluateImmediateStatus()
        let warmedCount = await feedProcessor.warmupHistoricalCandles(
            for: symbols,
            isAfterRegularClose: scheduler.isAfterRegularCloseOrClosed
        )
        if warmedCount > 0 {
            journalService.appendLog(level: .info, message: "종목 현재가 및 분봉 차트 동기화 완료 (" + String(warmedCount) + "개 종목)")
        }
    }
    
    /// 긴급 정지(Kill Switch)를 발동하고 사유를 기록·알림 전송하는 메서드
    func triggerEmergencyStop(reason: String = "사용자 수동 KILL SWITCH 버튼 클릭") async {
        await stateActor.setKillSwitch(true)
        await stopTrading()
        journalService.appendLog(
            level: .warning,
            message: "🚨 긴급 정지(Kill Switch) 발동 [사유: " + reason + "] - 모든 자동매매 및 시세 스트림 중단됨"
        )
        TradeNotificationService.shared.notify(
            category: .emergencyOrRiskBreach,
            title: "🚨 긴급 정지(Kill Switch) 발동",
            body: "사유: " + reason + " · 모든 자동매매 및 신규 주문이 차단되었습니다."
        )
    }
    
    /// 활성 매매 전략·예산·손실한도·미수차단 설정을 갱신하는 메서드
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
            journalService.appendLog(level: .info, message: "매매 전략 교체 완료: " + presetPrefix + strategy.strategyName + tfSuffix)
        }
        if let budget = newBudget {
            self.maxBudgetPerSymbol = budget
            journalService.appendLog(level: .info, message: "종목당 최대 투입 예산 변경: " + CurrencyFormatter.formatKRW(budget))
        }
        if let lossLimit = newDailyLossLimit {
            self.dailyRiskGuard = DailyRiskGuard(maxDailyLossAmount: lossLimit)
            journalService.appendLog(level: .info, message: "일일 최대 손실 한도 변경: -" + CurrencyFormatter.formatKRW(dailyRiskGuard.maxDailyLossAmount))
        }
        if let preventMargin = preventMarginTrading {
            self.cashOrderGuard = CashOrderGuard(preventMarginTrading: preventMargin)
            journalService.appendLog(level: .info, message: "미수 매매 설정 변경: " + (preventMargin ? "미수 차단 (현금 100% 한도 내)" : "미수 허용 (계좌 증거금률 적용)"))
        }
    }
    
    /// 수동 매수·매도 주문 실행을 주문 오케스트레이터에 위임하는 메서드
    func placeManualOrder(
        symbol: String,
        side: OrderRequest.Side,
        orderType: OrderRequest.OrderType,
        quantity: Int,
        price: Int
    ) async {
        await orderOrchestrator.placeManualOrder(
            symbol: symbol,
            side: side,
            orderType: orderType,
            quantity: quantity,
            price: price,
            cashOrderGuard: cashOrderGuard,
            onSellCompleted: { [weak self] in
                await self?.evaluateDailyLossLimitAfterTrade()
            }
        )
    }
    
    /// 보유 종목 일괄 시장가 청산을 주문 오케스트레이터에 위임하는 메서드
    func liquidateAllPositions() async {
        await orderOrchestrator.liquidateAllPositions()
    }
    
    /// 수신된 실시간 틱을 전략 엔진에 전달하고 피드 버퍼 적재, 호가 기반 미체결 관리 및 자동매매 시그널 실행을 조율하는 메서드
    private func handleIncomingTick(_ tick: MarketTickSnapshot) async {
        let outcome = await strategyEngine.processIncomingTickWithMetrics(tick)
        await feedProcessor.recordIncomingTick(
            tick,
            metrics: outcome.metrics,
            isAfterRegularClose: scheduler.isAfterRegularCloseOrClosed
        )
        
        guard isAutoTradingEnabled, scheduler.isMarketOpen, !isDailyLossLimitTriggered else {
            return
        }
        
        if tick.volume > 0 && tick.currentPrice > 0 {
            await orderOrchestrator.manageOpenOrderOnTickPrice(
                symbol: tick.symbol,
                currentPrice: tick.currentPrice
            )
        }
        
        switch outcome.signal {
        case .hold:
            break
        case .buy(let symbol, let price, let reason):
            await orderOrchestrator.executeAutoBuySignal(
                symbol: symbol,
                price: price,
                reason: reason,
                tickTimestamp: tick.timestamp,
                mutedSymbols: mutedSymbols,
                indexService: indexService,
                cashOrderGuard: cashOrderGuard,
                maxBudgetPerSymbol: maxBudgetPerSymbol
            )
        case .sell(let symbol, let price, let reason):
            await orderOrchestrator.executeAutoSellSignal(
                symbol: symbol,
                price: price,
                reason: reason,
                tickTimestamp: tick.timestamp,
                onSellCompleted: { [weak self] in
                    await self?.evaluateDailyLossLimitAfterTrade()
                }
            )
        }
    }
    
    /// 매도 체결 후 당일 누적 세후 실현손익이 일일 최대 손실 한도를 초과했는지 평가하는 헬퍼 메서드
    private func evaluateDailyLossLimitAfterTrade() async {
        guard !isDailyLossLimitTriggered else { return }
        let cumulativePnL = TradePerformanceSummary.calculate(from: journalService.executionRecords).totalRealizedPnL
        if dailyRiskGuard.isLossLimitBreached(cumulativeRealizedPnL: cumulativePnL) {
            isDailyLossLimitTriggered = true
            let cumText = CurrencyFormatter.formatSignedKRW(cumulativePnL)
            let limitText = CurrencyFormatter.formatKRW(dailyRiskGuard.maxDailyLossAmount)
            journalService.appendLog(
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
}

