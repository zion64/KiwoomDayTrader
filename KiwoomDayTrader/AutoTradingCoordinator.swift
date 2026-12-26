// ============================================================================
// 파일명: AutoTradingCoordinator.swift
// 생성일시: 2026-12-26 11:28:00
// 설명: 실시간 시세 수신 중 바스켓 종목 동기화, 이평 각도 기준 분봉 반영 및 NXT 프리마켓·정규장 자동매매 조율 모듈
// ============================================================================

import Foundation
import Combine
import AppKit

/// 실시간 시세 스트림 및 자동매매 주문 엔진을 분리 제어하는 최상위 조율자 클래스
@MainActor
final class AutoTradingCoordinator: ObservableObject {
    @Published private(set) var logs: [TradingLogEntry] = []
    @Published private(set) var executionRecords: [TradeExecutionRecord] = []
    @Published private(set) var liveMetricsMap: [String: SymbolLiveMetrics] = [:]
    @Published private(set) var liveCandlesMap: [String: [CandleTimeframeOption: [IntradayCandleBar]]] = [:]
    @Published private(set) var mutedSymbols: Set<String> = []
    @Published private(set) var isStreaming: Bool = false
    @Published private(set) var isAutoTradingEnabled: Bool = false
    @Published private(set) var accountSummary: AccountSummary = .empty
    @Published private(set) var isRefreshingAccount: Bool = false
    @Published private(set) var lastExportedJournalURL: URL?
    @Published private(set) var dailyRiskGuard: DailyRiskGuard = DailyRiskGuard(maxDailyLossAmount: 300_000)
    @Published private(set) var cashOrderGuard: CashOrderGuard = CashOrderGuard(preventMarginTrading: true)
    @Published private(set) var isDailyLossLimitTriggered: Bool = false
    
    var isRunning: Bool { isStreaming || isAutoTradingEnabled }
    
    let nameResolver: StockNameResolver
    
    private let marketStream: MarketStreamProtocol
    private let strategyEngine: BasketStrategyEngine
    private let orderExecutor: OrderExecutingProtocol
    private let accountClient: AccountQueryingProtocol
    private let minuteChartClient: MinuteChartQueryingProtocol?
    private let journalExporter: TradeJournalExporter
    private let stateActor: TradingStateActor
    private let scheduler: MarketScheduler
    
    private var streamTask: Task<Void, Never>?
    private var maxBudgetPerSymbol: Int
    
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
    }
    
    func toggleMuteSymbol(_ symbol: String) {
        if mutedSymbols.contains(symbol) {
            mutedSymbols.remove(symbol)
            appendLog(level: .info, symbol: symbol, message: "매수 일시 중지(뮤트) 해제 - 신규 매수 진입 재개")
        } else {
            mutedSymbols.insert(symbol)
            appendLog(level: .warning, symbol: symbol, message: "매수 일시 중지(뮤트) 설정 - 시세 관찰만 유지하고 신규 매수 차단")
        }
    }
    
    func updateWatchlist(_ watchlist: [String]) async {
        let combinedSymbols = Array(Set(watchlist).union(accountSummary.holdings.map { $0.symbol }))
        await nameResolver.resolveSymbols(combinedSymbols)
        await strategyEngine.updateWatchlist(combinedSymbols)
        
        let newlyAdded = combinedSymbols.filter { liveMetricsMap[$0] == nil }
        if !newlyAdded.isEmpty {
            await warmupHistoricalCandles(for: newlyAdded)
        }
        
        if isStreaming {
            do {
                try await marketStream.subscribe(symbols: combinedSymbols)
                if !newlyAdded.isEmpty {
                    appendLog(level: .info, message: "바스켓 변경 반영 - 실시간 시세 구독 갱신 (\(combinedSymbols.count)개 종목)")
                }
            } catch {
                appendLog(level: .error, message: "바스켓 변경 시세 구독 실패: \(error.localizedDescription)")
            }
        }
    }
    
    func refreshAccountSummary() async {
        guard !isRefreshingAccount else { return }
        isRefreshingAccount = true
        defer { isRefreshingAccount = false }
        
        do {
            let summary = try await accountClient.fetchAccountSummary()
            self.accountSummary = summary
            
            var discoveredNames: [String: String] = [:]
            for holding in summary.holdings {
                discoveredNames[holding.symbol] = holding.symbolName
                await strategyEngine.recordEntryFill(symbol: holding.symbol, filledPrice: holding.averageBuyPrice)
            }
            nameResolver.registerKnownNames(discoveredNames)
            await stateActor.syncHoldings(from: summary.holdings)
        } catch {
            appendLog(level: .error, message: "계좌 평가현황 조회 실패: \(error.localizedDescription)")
        }
    }
    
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
            appendLog(level: .info, message: "매매 일지 CSV 저장 완료: \(savedURL.lastPathComponent)")
        } catch {
            appendLog(level: .error, message: "매매 일지 CSV 저장 실패: \(error.localizedDescription)")
        }
    }
    
    func revealLastJournalInFinder() {
        guard let url = lastExportedJournalURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    
    func startMarketStreaming(watchlist: [String]) async {
        guard !isStreaming else { return }
        isStreaming = true
        
        await refreshAccountSummary()
        let combinedSymbols = Array(Set(watchlist).union(accountSummary.holdings.map { $0.symbol }))
        await nameResolver.resolveSymbols(combinedSymbols)
        await strategyEngine.updateWatchlist(combinedSymbols)
        await warmupHistoricalCandles(for: combinedSymbols)
        
        appendLog(level: .info, message: "실시간 시세 수신 시작 (\(combinedSymbols.count)개 종목 스트림 연결)")
        
        let tickStream = await marketStream.connectAndStream()
        do {
            try await marketStream.subscribe(symbols: combinedSymbols)
        } catch {
            appendLog(level: .error, message: "관심종목 시세 구독 실패: \(error.localizedDescription)")
        }
        
        streamTask = Task { [weak self] in
            for await tick in tickStream {
                guard let self = self, !Task.isCancelled else { break }
                await self.handleIncomingTick(tick)
            }
        }
    }
    
    func stopMarketStreaming() async {
        if isAutoTradingEnabled {
            await stopAutoTrading()
        }
        isStreaming = false
        streamTask?.cancel()
        streamTask = nil
        await marketStream.disconnect()
        appendLog(level: .info, message: "실시간 시세 수신 종료 완료")
    }
    
    func startAutoTrading(watchlist: [String]) async {
        let currentPnL = TradePerformanceSummary.calculate(from: executionRecords).totalRealizedPnL
        if dailyRiskGuard.isLossLimitBreached(cumulativeRealizedPnL: currentPnL) {
            appendLog(level: .error, message: "일일 최대 손실 한도(-\(dailyRiskGuard.maxDailyLossAmount)원) 초과 상태로 자동매매 시작이 차단되었습니다.")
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
        appendLog(level: .info, message: "자동매매 시작 (\(marginModeText), 일일 손실한도: -\(dailyRiskGuard.maxDailyLossAmount)원)")
        
        scheduler.startMonitoring { [weak self] in
            await self?.liquidateAllPositions()
        }
    }
    
    func stopAutoTrading() async {
        guard isAutoTradingEnabled else { return }
        isAutoTradingEnabled = false
        scheduler.stopMonitoring()
        appendLog(level: .info, message: "자동매매 종료 완료 (실시간 시세 수신은 계속 유지됨)")
    }
    
    func stopTrading() async {
        await stopAutoTrading()
        await stopMarketStreaming()
    }
    
    func warmupHistoricalCandles(for symbols: [String]) async {
        guard let chartClient = minuteChartClient, !symbols.isEmpty else { return }
        await nameResolver.resolveSymbols(symbols)
        await strategyEngine.updateWatchlist(symbols)
        
        var warmedCount = 0
        for symbol in symbols {
            if let bars = try? await chartClient.fetchRecent1MinBars(symbol: symbol, count: 60), !bars.isEmpty {
                if let initialMetrics = await strategyEngine.seedHistoricalCandles(symbol: symbol, bars: bars) {
                    liveMetricsMap[symbol] = initialMetrics
                }
                liveCandlesMap[symbol] = await strategyEngine.getCandleSnapshot(for: symbol)
                warmedCount += 1
            }
        }
        if warmedCount > 0 {
            appendLog(level: .info, message: "종목 현재가 및 분봉 차트 동기화 완료 ((warmedCount)개 종목)")
        }
    }
    func triggerEmergencyStop() async {
        await stateActor.setKillSwitch(true)
        await stopTrading()
        appendLog(level: .warning, message: "긴급 정지(Kill Switch) 발동 - 모든 자동매매 및 시세 스트림 중단됨")
        TradeNotificationService.shared.notify(
            category: .emergencyOrRiskBreach,
            title: "🚨 긴급 정지(Kill Switch) 발동",
            body: "모든 자동매매 및 신규 주문이 즉시 차단되었습니다."
        )
    }
    
    func updateTradingConfiguration(
        newStrategy: TradingStrategyProtocol? = nil,
        angleTimeframe: CandleTimeframeOption? = nil,
        newBudget: Int? = nil,
        newDailyLossLimit: Int? = nil,
        preventMarginTrading: Bool? = nil
    ) async {
        if let strategy = newStrategy {
            await strategyEngine.updateStrategy(strategy, angleTimeframe: angleTimeframe)
            let tfSuffix = angleTimeframe.map { " [\($0.rawValue) 기준]" } ?? ""
            appendLog(level: .info, message: "매매 전략 교체 완료: \(strategy.strategyName)\(tfSuffix)")
        }
        if let budget = newBudget {
            self.maxBudgetPerSymbol = budget
            appendLog(level: .info, message: "종목당 최대 투입 예산 변경: \(budget)원")
        }
        if let lossLimit = newDailyLossLimit {
            self.dailyRiskGuard = DailyRiskGuard(maxDailyLossAmount: lossLimit)
            appendLog(level: .info, message: "일일 최대 손실 한도 변경: -\(dailyRiskGuard.maxDailyLossAmount)원")
        }
        if let preventMargin = preventMarginTrading {
            self.cashOrderGuard = CashOrderGuard(preventMarginTrading: preventMargin)
            appendLog(level: .info, message: "미수 매매 설정 변경: \(preventMargin ? "미수 차단 (현금 100% 한도 내)" : "미수 허용 (계좌 증거금률 적용)")")
        }
    }
    
    func liquidateAllPositions() async {
        appendLog(level: .warning, message: "보유 종목 일괄 시장가 청산 시작")
        let holdings = await stateActor.getAllHoldings()
        
        for (symbol, quantity) in holdings where quantity > 0 {
            guard await stateActor.canExecuteOrder(for: symbol) else { continue }
            await stateActor.lockSymbol(symbol)
            
            let existingHolding = accountSummary.holdings.first { $0.symbol == symbol }
            let avgBuyPrice = existingHolding?.averageBuyPrice ?? 0
            let estSellPrice = existingHolding?.currentPrice ?? avgBuyPrice
            
            let request = OrderRequest(
                symbol: symbol,
                side: .sell,
                orderType: .market,
                quantity: quantity,
                price: 0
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
                        reason: "일괄 시장가 청산"
                    )
                    appendLog(level: .trade, symbol: symbol, message: "일괄 청산 주문 완료 (\(quantity)주)")
                } else {
                    await stateActor.unlockSymbol(symbol)
                    appendLog(level: .error, symbol: symbol, message: "일괄 청산 실패: \(result.message)")
                }
            } catch {
                await stateActor.unlockSymbol(symbol)
                appendLog(level: .error, symbol: symbol, message: "일괄 청산 통신 오류: \(error.localizedDescription)")
            }
        }
        await refreshAccountSummary()
    }
    
    private func handleIncomingTick(_ tick: MarketTickSnapshot) async {
        accountSummary.updateLivePrice(symbol: tick.symbol, newPrice: tick.currentPrice)
        
        let outcome = await strategyEngine.processIncomingTickWithMetrics(tick)
        if let updatedMetrics = outcome.metrics {
            liveMetricsMap[tick.symbol] = updatedMetrics
        }
        liveCandlesMap[tick.symbol] = await strategyEngine.getCandleSnapshot(for: tick.symbol)
        
        guard isAutoTradingEnabled, scheduler.isMarketOpen, !isDailyLossLimitTriggered else {
            return
        }
        
        switch outcome.signal {
        case .hold:
            break
        case .buy(let symbol, let price, let reason):
            guard !mutedSymbols.contains(symbol) else { return }
            appendLog(level: .signal, symbol: symbol, message: "매수 시그널 포착: \(reason)")
            await executeBuySignal(symbol: symbol, price: price, reason: reason)
        case .sell(let symbol, let price, let reason):
            appendLog(level: .signal, symbol: symbol, message: "매도 시그널 포착: \(reason)")
            await executeSellSignal(symbol: symbol, price: price, reason: reason)
        }
    }
    
    private func executeBuySignal(symbol: String, price: Int, reason: String) async {
        guard price > 0, isAutoTradingEnabled, !isDailyLossLimitTriggered, !mutedSymbols.contains(symbol) else { return }
        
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
        guard await stateActor.canExecuteOrder(for: symbol) else { return }
        await stateActor.lockSymbol(symbol)
        
        let request = OrderRequest(
            symbol: symbol,
            side: .buy,
            orderType: .limit,
            quantity: quantity,
            price: price
        )
        
        do {
            let result = try await orderExecutor.placeOrder(request)
            if result.isSuccess {
                await stateActor.unlockSymbol(symbol, updatedQuantity: quantity)
                await strategyEngine.recordEntryFill(symbol: symbol, filledPrice: price)
                
                let stockTitle = nameResolver.displayName(for: symbol)
                let record = TradeExecutionRecord(
                    symbol: symbol,
                    stockName: stockTitle,
                    side: .buy,
                    quantity: quantity,
                    price: price,
                    reason: reason
                )
                executionRecords.append(record)
                
                appendLog(level: .trade, symbol: symbol, message: "매수 주문 체결 성공 (\(quantity)주 @ \(price)원)")
                TradeNotificationService.shared.notify(
                    category: .buyExecuted,
                    title: "📈 매수 체결: \(stockTitle)",
                    body: "\(quantity)주 @ \(price)원 (\(reason))"
                )
                await refreshAccountSummary()
            } else {
                await stateActor.unlockSymbol(symbol)
                appendLog(level: .error, symbol: symbol, message: "매수 주문 거부: \(result.message)")
            }
        } catch {
            await stateActor.unlockSymbol(symbol)
            appendLog(level: .error, symbol: symbol, message: "매수 주문 오류: \(error.localizedDescription)")
        }
    }
    
    private func executeSellSignal(symbol: String, price: Int, reason: String) async {
        let holdings = await stateActor.getAllHoldings()
        guard let currentQty = holdings[symbol], currentQty > 0 else { return }
        guard await stateActor.canExecuteOrder(for: symbol) else { return }
        
        let avgBuyPrice = accountSummary.holdings.first { $0.symbol == symbol }?.averageBuyPrice ?? price
        await stateActor.lockSymbol(symbol)
        
        let request = OrderRequest(
            symbol: symbol,
            side: .sell,
            orderType: .limit,
            quantity: currentQty,
            price: price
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
                    reason: reason
                )
                let stockTitle = nameResolver.displayName(for: symbol)
                appendLog(level: .trade, symbol: symbol, message: "매도 주문 체결 성공 (\(currentQty)주 @ \(price)원, 세후 \(netPnL > 0 ? "+" : "")\(netPnL)원)")
                TradeNotificationService.shared.notify(
                    category: netPnL >= 0 ? .sellProfitExecuted : .sellLossExecuted,
                    title: netPnL >= 0 ? "💰 익절 매도 체결: \(stockTitle)" : "📉 손절/청산 체결: \(stockTitle)",
                    body: "\(currentQty)주 @ \(price)원 · 세후손익 \(netPnL > 0 ? "+" : "")\(netPnL)원"
                )
                await refreshAccountSummary()
                await evaluateDailyLossLimitAfterTrade()
            } else {
                await stateActor.unlockSymbol(symbol)
                appendLog(level: .error, symbol: symbol, message: "매도 주문 거부: \(result.message)")
            }
        } catch {
            await stateActor.unlockSymbol(symbol)
            appendLog(level: .error, symbol: symbol, message: "매도 주문 오류: \(error.localizedDescription)")
        }
    }
    
    private func evaluateDailyLossLimitAfterTrade() async {
        guard !isDailyLossLimitTriggered else { return }
        let cumulativePnL = TradePerformanceSummary.calculate(from: executionRecords).totalRealizedPnL
        
        if dailyRiskGuard.isLossLimitBreached(cumulativeRealizedPnL: cumulativePnL) {
            isDailyLossLimitTriggered = true
            appendLog(
                level: .error,
                message: "일일 최대 손실 한도 도달(누적 (cumulativePnL)원 / 한도 -(dailyRiskGuard.maxDailyLossAmount)원) - 잔여 포지션 청산 및 자동 정지 발동"
            )
            TradeNotificationService.shared.notify(
                category: .emergencyOrRiskBreach,
                title: "🛑 일일 최대 손실 한도 도달 자동 정지",
                body: "당일 누적 손실 (cumulativePnL)원 도달로 전량 청산 및 매매가 차단되었습니다."
            )
            await liquidateAllPositions()
            await triggerEmergencyStop()
        }
    }
    @discardableResult
    private func recordSellExecution(
        symbol: String,
        quantity: Int,
        sellPrice: Int,
        avgBuyPrice: Int,
        reason: String
    ) -> Int {
        let grossBuy = avgBuyPrice * quantity
        let grossSell = sellPrice * quantity
        let estimatedCost = Int(Double(grossSell) * TradeCostCalculator.defaultRoundTripCostRate)
        let netPnL = (grossSell - grossBuy) - estimatedCost
        let returnRate = grossBuy > 0 ? (Double(netPnL) / Double(grossBuy)) * 100.0 : 0.0
        let record = TradeExecutionRecord(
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
    private func appendLog(level: TradingLogEntry.Level, symbol: String? = nil, message: String) {
        let entry = TradingLogEntry(level: level, symbol: symbol, message: message)
        logs.insert(entry, at: 0)
        if logs.count > 500 {
            logs.removeLast(logs.count - 500)
        }
    }
}
