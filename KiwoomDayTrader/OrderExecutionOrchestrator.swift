// [OrderExecutionOrchestrator.swift - 블럭 1/2]
// ============================================================================
// 파일명: OrderExecutionOrchestrator.swift
// 설명: 자동 매수·매도, 수동 주문, 일괄 시장가 청산, 실시간 체결통보(00/04) 동기화 및 미체결 중복 발주 방지 전담 엔진 모듈
// 변경이력:
// 1. 2026-12-29 19:45, AutoTradingCoordinator에서 주문 집행·잔고 동기화·세후손익 계산·중복발주 방지 책임을 독립 객체로 분리
// ============================================================================

import Foundation
import Combine

/// 자동·수동 주문 집행, 실시간 체결통보(00/04) 동기화 및 잔고 상태 관리를 전담하는 오케스트레이터 클래스
@MainActor
final class OrderExecutionOrchestrator: ObservableObject {
    @Published var accountSummary: AccountSummary = .empty
    @Published private(set) var isRefreshingAccount: Bool = false
    
    private let orderExecutor: OrderExecutingProtocol
    private let accountClient: AccountQueryingProtocol
    private let strategyEngine: BasketStrategyEngine
    private let stateActor: TradingStateActor
    private let nameResolver: StockNameResolver
    private let journalService: TradingJournalAndAuditService
    private let feedProcessor: MarketFeedBatchProcessor
    private let scheduler: MarketScheduler
    private let isSimulationMode: Bool
    
    private var hasReceivedLiveExecutionNotice: Bool = false
    private var recentOrderDispatchTimestamp: [String: Date] = .init()
    private var throttledGuardLogTime: [String: Date] = .init()
    
    /// 주문·계좌·전략엔진·상태액터·일지서비스 의존성을 주입받아 초기화하는 생성자
    init(
        orderExecutor: OrderExecutingProtocol,
        accountClient: AccountQueryingProtocol,
        strategyEngine: BasketStrategyEngine,
        stateActor: TradingStateActor,
        nameResolver: StockNameResolver,
        journalService: TradingJournalAndAuditService,
        feedProcessor: MarketFeedBatchProcessor,
        scheduler: MarketScheduler,
        isSimulationMode: Bool
    ) {
        self.orderExecutor = orderExecutor
        self.accountClient = accountClient
        self.strategyEngine = strategyEngine
        self.stateActor = stateActor
        self.nameResolver = nameResolver
        self.journalService = journalService
        self.feedProcessor = feedProcessor
        self.scheduler = scheduler
        self.isSimulationMode = isSimulationMode
    }
    
    /// 시세 스트림 종료 시 실시간 체결통보 수신 플래그와 주문 발주 이력을 초기화하는 메서드
    func resetSessionFlags() {
        hasReceivedLiveExecutionNotice = false
        recentOrderDispatchTimestamp.removeAll()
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
            journalService.appendLog(level: .error, message: "계좌 평가현황 조회 실패: " + error.localizedDescription)
        }
    }
    
    /// WebSocket 실시간 주문체결(00)·잔고(04) 통보 수신 시 REST API 호출 없이 즉시 계좌 잔고 및 보유종목을 동기화하는 메서드
    func handleExecutionNotice(_ notice: OrderExecutionNotice) async {
        hasReceivedLiveExecutionNotice = true
        if !notice.stockName.isEmpty {
            nameResolver.registerKnownNames([notice.symbol: notice.stockName])
        }
        
        var updatedHoldings = accountSummary.holdings
        let currentPrice = feedProcessor.latestKnownPrice(for: notice.symbol)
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
            recentOrderDispatchTimestamp.removeValue(forKey: notice.symbol)
            let sideText = notice.side == .sell ? "매도" : "매수"
            let qtyText = CurrencyFormatter.formatDecimal(notice.filledQuantity)
            let priceText = CurrencyFormatter.formatKRW(notice.filledPrice)
            journalService.appendLog(
                level: .info,
                symbol: notice.symbol,
                message: "⚡️ [WS 체결통보(00)] " + sideText + " " + qtyText + "주 @ " + priceText + " (잔고 즉시 반영)"
            )
        }
    }
    // [OrderExecutionOrchestrator.swift - 블럭 2/2]
    /// 검증된 자동매매 매수 시그널에 대해 다중 리스크 가드 및 중복 발주 방지 쿨다운을 거쳐 지정가 매수를 실행하는 메서드
    func executeAutoBuySignal(
        symbol: String,
        price: Int,
        reason: String,
        tickTimestamp: Date,
        mutedSymbols: Set<String>,
        indexService: MarketOverviewIndexService?,
        cashOrderGuard: CashOrderGuard,
        maxBudgetPerSymbol: Int
    ) async {
        if let lastDispatch = recentOrderDispatchTimestamp[symbol], Date().timeIntervalSince(lastDispatch) < 2.5 {
            return
        }
        
        let scores = feedProcessor.liveMetricsMap.values.map { $0.sentimentScore }
        let avgSentiment = scores.isEmpty ? nil : (scores.reduce(0, +) / scores.count)
        
        let verdict = TradeRiskGuardEvaluator.evaluateAutoBuyEntry(
            symbol: symbol,
            orderPrice: price,
            mutedSymbols: mutedSymbols,
            nameResolver: nameResolver,
            referenceInfo: feedProcessor.symbolReferenceInfoMap[symbol],
            scheduler: scheduler,
            indexService: indexService,
            averageBasketSentiment: avgSentiment,
            cashOrderGuard: cashOrderGuard,
            maxBudgetPerSymbol: maxBudgetPerSymbol,
            availableDeposit: accountSummary.depositAmount
        )
        
        switch verdict {
        case .blocked(let blockReason, let shouldLogThrottled):
            if shouldLogThrottled {
                let now = Date()
                if let lastLog = throttledGuardLogTime[symbol], now.timeIntervalSince(lastLog) < 60.0 {
                    return
                }
                throttledGuardLogTime[symbol] = now
                journalService.appendLog(level: .warning, symbol: symbol, message: blockReason)
            }
            return
            
        case .allowed(let quantity):
            let built = await TradeRiskGuardEvaluator.buildValidatedOrderRequest(
                symbol: symbol,
                side: .buy,
                orderType: .limit,
                quantity: quantity,
                price: price,
                isNXTExtendedSession: scheduler.isNXTExtendedSessionActive
            )
            guard let request = built.request else {
                if let msg = built.rejectionMessage {
                    journalService.appendLog(level: .warning, symbol: symbol, message: msg)
                }
                return
            }
            
            guard await stateActor.canExecuteOrder(for: symbol) else { return }
            await stateActor.lockSymbol(symbol)
            recentOrderDispatchTimestamp[symbol] = Date()
            journalService.appendLog(level: .signal, symbol: symbol, message: "매수 시그널 포착: " + reason)
            
            let priceText = CurrencyFormatter.formatKRW(price)
            let qtyText = CurrencyFormatter.formatDecimal(quantity)
            journalService.appendLog(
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
                    journalService.appendExecutionRecord(record)
                    journalService.appendLog(level: .trade, symbol: symbol, message: "매수 주문 체결 성공 (" + qtyText + "주 @ " + priceText + ")")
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
                    recentOrderDispatchTimestamp.removeValue(forKey: symbol)
                    await stateActor.unlockSymbol(symbol)
                    journalService.appendLog(level: .error, symbol: symbol, message: "매수 주문 거부: " + result.message)
                }
            } catch {
                recentOrderDispatchTimestamp.removeValue(forKey: symbol)
                await stateActor.unlockSymbol(symbol)
                journalService.appendLog(level: .error, symbol: symbol, message: "매수 주문 오류: " + error.localizedDescription)
            }
        }
    }
    
    /// 검증된 자동매매 매도 시그널에 대해 지정가 청산 주문을 실행하고 세후 손익을 반환하는 메서드
    func executeAutoSellSignal(
        symbol: String,
        price: Int,
        reason: String,
        tickTimestamp: Date,
        onSellCompleted: () async -> Void
    ) async {
        let holdings = await stateActor.getAllHoldings()
        guard let currentQty = holdings[symbol], currentQty > 0 else { return }
        guard await stateActor.canExecuteOrder(for: symbol) else { return }
        
        let built = await TradeRiskGuardEvaluator.buildValidatedOrderRequest(
            symbol: symbol,
            side: .sell,
            orderType: .limit,
            quantity: currentQty,
            price: price,
            isNXTExtendedSession: scheduler.isNXTExtendedSessionActive
        )
        guard let request = built.request else { return }
        
        let avgBuyPrice = accountSummary.holdings.first { $0.symbol == symbol }?.averageBuyPrice ?? price
        await stateActor.lockSymbol(symbol)
        journalService.appendLog(level: .signal, symbol: symbol, message: "매도 시그널 포착: " + reason)
        
        let priceText = CurrencyFormatter.formatKRW(price)
        let qtyText = CurrencyFormatter.formatDecimal(currentQty)
        journalService.appendLog(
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
                journalService.appendLog(level: .trade, symbol: symbol, message: "매도 주문 체결 성공 (" + qtyText + "주 @ " + priceText + ", 세후 " + pnlText + ")")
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
                await onSellCompleted()
            } else {
                await stateActor.unlockSymbol(symbol)
                journalService.appendLog(level: .error, symbol: symbol, message: "매도 주문 거부: " + result.message)
            }
        } catch {
            await stateActor.unlockSymbol(symbol)
            journalService.appendLog(level: .error, symbol: symbol, message: "매도 주문 오류: " + error.localizedDescription)
        }
    }
    
    /// 개별 종목 카드에서 지정가 또는 시장가 수동 매수·매도 주문을 즉시 실행하는 메서드
    func placeManualOrder(
        symbol: String,
        side: OrderRequest.Side,
        orderType: OrderRequest.OrderType,
        quantity: Int,
        price: Int,
        cashOrderGuard: CashOrderGuard,
        onSellCompleted: () async -> Void
    ) async {
        guard quantity > 0 else {
            journalService.appendLog(level: .warning, symbol: symbol, message: "수동 주문 거부: 주문 수량은 1주 이상이어야 합니다.")
            return
        }
        
        let currentPrice = feedProcessor.latestKnownPrice(for: symbol) ?? price
        let effectivePrice = (orderType == .market) ? currentPrice : price
        guard effectivePrice > 0 else {
            journalService.appendLog(level: .warning, symbol: symbol, message: "수동 주문 거부: 유효한 주문 단가가 없습니다.")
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
                    journalService.appendLog(level: .warning, symbol: symbol, message: "수동 매수 거부 (미수차단): 주문금액 " + reqText + " > 주문가능 예수금 " + depText)
                    return
                }
            }
        } else {
            guard currentQty >= quantity else {
                journalService.appendLog(level: .warning, symbol: symbol, message: "수동 매도 거부: 매도 가능 보유수량(" + CurrencyFormatter.formatDecimal(currentQty) + "주) 부족")
                return
            }
        }
        let built = await TradeRiskGuardEvaluator.buildValidatedOrderRequest(
            symbol: symbol,
            side: side,
            orderType: orderType,
            quantity: quantity,
            price: orderType == .market ? currentPrice : price,
            isNXTExtendedSession: scheduler.isNXTExtendedSessionActive
        )
        guard let request = built.request else {
            if let msg = built.rejectionMessage {
                journalService.appendLog(level: .warning, symbol: symbol, message: msg)
            }
            return
        }
        await stateActor.lockSymbol(symbol)
        let isMakerLimit = (orderType == .limit || request.forceLimitOrder)
        let typeTag = orderType == .market ? "시장가" : "지정가"
        let sideTag = side == .buy ? "매수" : "매도"
        let reasonText = "수동 주문 (" + typeTag + ")"
        let candleTime = feedProcessor.latestTickTimestamp(for: symbol)
        let qtyStr = CurrencyFormatter.formatDecimal(quantity)
        let priceStr = CurrencyFormatter.formatKRW(effectivePrice)
        journalService.appendLog(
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
                    journalService.appendExecutionRecord(record)
                    journalService.appendLog(level: .trade, symbol: symbol, message: "👆 수동 매수 체결 (" + typeTag + " " + qtyText + "주 @ " + priceText + ")")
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
                    journalService.appendLog(level: .trade, symbol: symbol, message: "👆 수동 매도 체결 (" + typeTag + " " + qtyText + "주 @ " + priceText + ", 세후 " + pnlText + ")")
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
                    await onSellCompleted()
                }
            } else {
                await stateActor.unlockSymbol(symbol)
                journalService.appendLog(level: .error, symbol: symbol, message: "수동 주문 거부: " + result.message)
            }
        } catch {
            await stateActor.unlockSymbol(symbol)
            journalService.appendLog(level: .error, symbol: symbol, message: "수동 주문 오류: " + error.localizedDescription)
        }
    }
    /// 현재 보유 중인 모든 포지션을 시장가 일괄 매도 청산하는 메서드
    func liquidateAllPositions() async {
        journalService.appendLog(level: .warning, message: "보유 종목 일괄 시장가 청산 시작")
        let holdings = await stateActor.getAllHoldings()
        let exchangeOpt = SystemSettingsStore.current.exchangeOption
        for (symbol, quantity) in holdings where quantity > 0 {
            guard await stateActor.canExecuteOrder(for: symbol) else { continue }
            await stateActor.lockSymbol(symbol)
            let existingHolding = accountSummary.holdings.first { $0.symbol == symbol }
            let avgBuyPrice = existingHolding?.averageBuyPrice ?? 0
            let estSellPrice = existingHolding?.currentPrice ?? avgBuyPrice
            let candleTime = feedProcessor.latestTickTimestamp(for: symbol)
            let request = OrderRequest(
                symbol: symbol,
                side: .sell,
                orderType: .market,
                quantity: quantity,
                price: 0,
                exchangeOption: exchangeOpt
            )
            journalService.appendLog(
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
                    journalService.appendLog(level: .trade, symbol: symbol, message: "일괄 청산 주문 완료 (" + CurrencyFormatter.formatDecimal(quantity) + "주)")
                } else {
                    await stateActor.unlockSymbol(symbol)
                    journalService.appendLog(level: .error, symbol: symbol, message: "일괄 청산 실패: " + result.message)
                }
            } catch {
                await stateActor.unlockSymbol(symbol)
                journalService.appendLog(level: .error, symbol: symbol, message: "일괄 청산 통신 오류: " + error.localizedDescription)
            }
        }
    }
    /// 주문 체결 성공 직후 잔고조회 REST API(kt00004) 중복 호출 없이 로컬 잔고·예수금을 즉시 낙관적 갱신하는 헬퍼 메서드
    private func syncAfterOrderExecution(
        symbol: String,
        side: OrderRequest.Side,
        quantity: Int,
        filledPrice: Int,
        isMakerLimitOrder: Bool
    ) async {
        if isSimulationMode || !hasReceivedLiveExecutionNotice {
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
    /// 매도 체결 건의 세후 실현손익과 수익률을 계산하여 매매 기록에 추가하는 헬퍼 메서드
    @discardableResult
    private func recordSellExecution(
        symbol: String,
        quantity: Int,
        sellPrice: Int,
        avgBuyPrice: Int,
        isMakerLimitOrder: Bool,
        reason: String,
        chartCandleTimestamp: Date?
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
        journalService.appendExecutionRecord(record)
        return netPnL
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
}
