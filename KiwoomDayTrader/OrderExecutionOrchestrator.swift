// [OrderExecutionOrchestrator.swift - 블럭 1/14]
// ============================================================================
// 파일명: OrderExecutionOrchestrator.swift
// 설명: 원자적 주문 잠금, REST 주문 접수 vs 실시간 체결통보(00/04) 분리, 호가 기반 미체결 매수 취소(kt10003)·손절 1호가 정정(kt10002) 및 영구 감사 로깅 전담 모듈
// 변경이력:
// 1. 2026-12-29 19:45, AutoTradingCoordinator에서 주문 집행·잔고 동기화·세후손익 계산·중복발주 방지 책임을 독립 객체로 분리
// 2. 2026-12-29 23:28, 주문 접수(OrderResult)와 실제 체결(00/04) 분리, 원자적 tryAcquireOrderLock 적용 및 00 통보 기반 매매일지·손익 확정으로 결함 수정
// 3. 2026-12-29 23:37, OrderResult.orderNumber 옵셔널 언래핑(result.orderNumber ?? "") 적용
// 4. 2026-12-30 01:48, 시간 경과 변수 배제 — 지정가 매수 2호가 이상 상승 이탈 시 즉시 취소(kt10003), 손익분기점 아래 지정가 손절매도 미체결 시 즉시 현재가 1호가 아래 정정(kt10002) 추가
// 5. 2026-12-31 10:32, 2계층 로깅 정책 반영 — 모든 주문요청·정정·취소·거부·오류 및 체결응답 로그에 persistToAudit: true 명시
// 6. 2027-01-01 19:03, 04 잔고통보 후 공유 REST 리미터를 통한 디바운스 계좌 재조회로 예수금 0원 갱신
// 7. 2027-01-02, 최종 수량과 실시간 체결 가능 호가 단계별 잔량을 모든 주문 제출 전에 검증
// ============================================================================

import Foundation
import Combine

/// 자동·수동 주문 집행, 실시간 체결통보(00/04) 기반 원장 확정, 호가 기반 미체결 관리 및 잔고 관리를 전담하는 오케스트레이터 클래스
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
    
    private var recentOrderDispatchTimestamp: [String: Date] = .init()
    private var throttledGuardLogTime: [String: Date] = .init()
    private var onLiveSellCompletedCallback: (() async -> Void)?
    private var balanceNoticeRefreshTask: Task<Void, Never>?
    private var shouldRefreshAccountAfterCurrentRefresh = false
    private let balanceNoticeRefreshDebounceNanoseconds: UInt64 = 500_000_000
    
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
    // [OrderExecutionOrchestrator.swift - 블럭 2/14]
    /// 매도 체결 완료 시 상위 일일 손실 한도 평가를 호출하기 위한 콜백을 등록하는 메서드
    func setOnSellCompletedCallback(_ callback: (() async -> Void)?) {
        self.onLiveSellCompletedCallback = callback
    }
    
    /// 시세 스트림 종료 시 주문 발주 이력 및 미체결 대기 잠금을 초기화하는 메서드
    func resetSessionFlags() {
        recentOrderDispatchTimestamp.removeAll()
        Task {
            await stateActor.clearAllOpenOrders()
        }
    }
    
    /// 계좌 예수금 및 보유종목 평가현황을 조회하여 잔고 상태와 전략 엔진 보유단가를 동기화하는 메서드
    func refreshAccountSummary() async {
        guard !isRefreshingAccount else { return }
        isRefreshingAccount = true
        defer {
            isRefreshingAccount = false
            if shouldRefreshAccountAfterCurrentRefresh {
                shouldRefreshAccountAfterCurrentRefresh = false
                scheduleAccountSummaryRefreshAfterBalanceNotice()
            }
        }
        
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
            journalService.appendLog(level: .error, message: "계좌 평가현황 조회 실패: " + error.localizedDescription, persistToAudit: false)
        }
    }

    private func scheduleAccountSummaryRefreshAfterBalanceNotice() {
        guard !isSimulationMode else { return }
        guard !isRefreshingAccount else {
            shouldRefreshAccountAfterCurrentRefresh = true
            return
        }

        balanceNoticeRefreshTask?.cancel()
        let debounceNanoseconds = balanceNoticeRefreshDebounceNanoseconds
        balanceNoticeRefreshTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: debounceNanoseconds)
            } catch {
                return
            }

            guard let self, !Task.isCancelled else { return }
            self.balanceNoticeRefreshTask = nil
            guard !self.isRefreshingAccount else {
                self.shouldRefreshAccountAfterCurrentRefresh = true
                return
            }
            await self.refreshAccountSummary()
        }
    }
    // [OrderExecutionOrchestrator.swift - 블럭 3/14]
    /// WebSocket 실시간 주문체결(00)·잔고(04) 통보 수신 시 실제 체결 델타만큼 매매일지·손익·알림·잔고를 확정하는 메서드
    func handleExecutionNotice(_ notice: OrderExecutionNotice) async {
        if !notice.stockName.isEmpty {
            nameResolver.registerKnownNames([notice.symbol: notice.stockName])
        }
        
        if notice.noticeType == "00", notice.filledQuantity > 0 {
            let fillResult = await stateActor.consumeExecutionFillDelta(
                symbol: notice.symbol,
                orderNumber: notice.orderNumber,
                reportedFilledQuantity: notice.filledQuantity
            )
            let deltaQty = fillResult.deltaQuantity
            if deltaQty > 0 {
                let matched = fillResult.matchedOrder
                let resolvedSide = notice.side ?? matched?.side ?? .buy
                let resolvedPrice = notice.filledPrice > 0 ? notice.filledPrice : (matched?.orderPrice ?? 0)
                let reasonText = matched?.reason ?? "실시간 체결통보(00)"
                let isMaker = matched?.isMakerLimitOrder ?? true
                let candleTime = matched?.chartCandleTimestamp ?? notice.timestamp
                let stockTitle = nameResolver.displayName(for: notice.symbol)
                let qtyText = CurrencyFormatter.formatDecimal(deltaQty)
                let priceText = CurrencyFormatter.formatKRW(resolvedPrice)
                
                if resolvedSide == .buy {
                    await strategyEngine.recordEntryFill(symbol: notice.symbol, filledPrice: resolvedPrice)
                    let record = TradeExecutionRecord(
                        chartCandleTimestamp: candleTime,
                        symbol: notice.symbol,
                        stockName: stockTitle,
                        side: .buy,
                        quantity: deltaQty,
                        price: resolvedPrice,
                        reason: reasonText
                    )
                    journalService.appendExecutionRecord(record)
                    journalService.appendLog(
                        level: .trade,
                        symbol: notice.symbol,
                        message: "⚡️ [WS 매수 체결 확정] " + qtyText + "주 @ " + priceText + (fillResult.isFullyFilled ? " (전량체결)" : " (부분체결)"),
                        persistToAudit: true
                    )
                    TradeNotificationService.shared.notify(
                        category: .buyExecuted,
                        title: "📈 매수 체결: " + stockTitle,
                        body: qtyText + "주 @ " + priceText + " (" + reasonText + ")"
                    )
                } else {
                    let existingAvg = accountSummary.holdings.first { $0.symbol == notice.symbol }?.averageBuyPrice ?? 0
                    let avgBuyPrice = existingAvg > 0 ? existingAvg : (matched?.avgBuyPriceSnapshot ?? resolvedPrice)
                    let netPnL = recordSellExecution(
                        symbol: notice.symbol,
                        quantity: deltaQty,
                        sellPrice: resolvedPrice,
                        avgBuyPrice: avgBuyPrice,
                        isMakerLimitOrder: isMaker,
                        reason: reasonText,
                        chartCandleTimestamp: candleTime
                    )
                    let pnlText = CurrencyFormatter.formatSignedKRW(netPnL)
                    journalService.appendLog(
                        level: .trade,
                        symbol: notice.symbol,
                        message: "⚡️ [WS 매도 체결 확정] " + qtyText + "주 @ " + priceText + ", 세후 " + pnlText + (fillResult.isFullyFilled ? " (전량체결)" : " (부분체결)"),
                        persistToAudit: true
                    )
                    TradeNotificationService.shared.notify(
                        category: netPnL >= 0 ? .sellProfitExecuted : .sellLossExecuted,
                        title: netPnL >= 0 ? "💰 매도 익절 체결: " + stockTitle : "📉 매도 손절/청산 체결: " + stockTitle,
                        body: qtyText + "주 @ " + priceText + " · 세후손익 " + pnlText
                    )
                    await onLiveSellCompletedCallback?()
                }
            }
            if fillResult.isFullyFilled {
                recentOrderDispatchTimestamp.removeValue(forKey: notice.symbol)
            }
        }
        // [OrderExecutionOrchestrator.swift - 블럭 4/14]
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
        
        self.accountSummary = AccountSummary(
            depositAmount: accountSummary.depositAmount,
            totalPurchaseAmount: updatedHoldings.reduce(0) { $0 + $1.totalPurchaseAmount },
            totalEvaluationAmount: updatedHoldings.reduce(0) { $0 + $1.totalEvaluationAmount },
            totalProfitLossAmount: updatedHoldings.reduce(0) { $0 + $1.profitLossAmount },
            totalProfitLossRate: accountSummary.totalProfitLossRate,
            holdings: updatedHoldings
        )
        await stateActor.syncHoldings(from: updatedHoldings)
        if notice.noticeType == "04" {
            scheduleAccountSummaryRefreshAfterBalanceNotice()
        }
    }
    // [OrderExecutionOrchestrator.swift - 블럭 5/14]
    /// 실시간 틱 수신 시 미체결 지정가 주문의 호가 위치를 검사하여 매수 2호가 이탈 취소(kt10003) 및 손익분기점 아래 손절 1호가 정정(kt10002)을 실행하는 메서드
    func manageOpenOrderOnTickPrice(symbol: String, currentPrice: Int) async {
        guard !isSimulationMode, currentPrice > 0 else { return }
        guard let openOrder = await stateActor.openOrder(for: symbol),
              !openOrder.isManualOrder,
              openOrder.isMakerLimitOrder,
              openOrder.remainingQuantity > 0,
              openOrder.orderPrice > 0 else {
            return
        }
        
        let tickUnit = krxStandardTickUnit(for: openOrder.orderPrice)
        
        if openOrder.side == .buy {
            // 지정가 매수: 현재가가 주문가보다 2호가 이상 더 날아가면 정정 없이 즉시 매수주문 취소
            if currentPrice >= openOrder.orderPrice + (tickUnit * 2) {
                guard let locked = await stateActor.tryBeginOrderMaintenance(for: symbol) else { return }
                let cancelQty = locked.remainingQuantity
                let ordPriceText = CurrencyFormatter.formatKRW(locked.orderPrice)
                let curPriceText = CurrencyFormatter.formatKRW(currentPrice)
                journalService.appendLog(
                    level: .trade,
                    symbol: symbol,
                    message: "🚫 [매수 2호가 이탈 즉시취소(kt10003)] 주문가 " + ordPriceText + " → 현재가 " + curPriceText + " (잔량 " + CurrencyFormatter.formatDecimal(cancelQty) + "주 취소)",
                    persistToAudit: true
                )
                do {
                    let canceled = try await orderExecutor.cancelOrder(
                        orderNumber: locked.orderNumber,
                        symbol: symbol,
                        quantity: cancelQty
                    )
                    if canceled {
                        await stateActor.completeOrderCancellation(for: symbol)
                        recentOrderDispatchTimestamp.removeValue(forKey: symbol)
                        journalService.appendLog(level: .trade, symbol: symbol, message: "✔️ 미체결 매수주문 취소 완료 (주문번호:" + locked.orderNumber + ")", persistToAudit: true)
                    } else {
                        await stateActor.releaseOrderLock(for: symbol)
                    }
                } catch {
                    await stateActor.releaseOrderLock(for: symbol)
                    journalService.appendLog(level: .error, symbol: symbol, message: "미체결 매수주문 취소 오류: " + error.localizedDescription, persistToAudit: true)
                }
            }
            // [OrderExecutionOrchestrator.swift - 블럭 6/14]
        } else {
            // 지정가 매도: 손익분기점(평균매입단가 + 왕복 거래비용 반영 단가) 아래의 손절 매도 시에만 1호가 아래 추격 정정
            let avgBuy = accountSummary.holdings.first { $0.symbol == symbol }?.averageBuyPrice ?? openOrder.avgBuyPriceSnapshot
            guard avgBuy > 0 else { return }
            
            let costRate = resolveEffectiveCostRate(isMakerLimitOrder: true)
            let breakEvenPrice = Int(ceil(Double(avgBuy) * (1.0 + costRate)))
            guard currentPrice < breakEvenPrice else { return }
            
            // 현재가가 기존 매도 주문가보다 낮아져 미체결 상태일 때 즉시 현재가 1호가 아래 지정가로 정정
            guard currentPrice < openOrder.orderPrice else { return }
            let curTick = krxStandardTickUnit(for: currentPrice)
            let targetModifyPrice = max(curTick, currentPrice - curTick)
            guard targetModifyPrice < openOrder.orderPrice else { return }
            
            guard let locked = await stateActor.tryBeginOrderMaintenance(for: symbol) else { return }
            let modQty = locked.remainingQuantity
            let oldText = CurrencyFormatter.formatKRW(locked.orderPrice)
            let newText = CurrencyFormatter.formatKRW(targetModifyPrice)
            let beText = CurrencyFormatter.formatKRW(breakEvenPrice)
            journalService.appendLog(
                level: .trade,
                symbol: symbol,
                message: "⚡️ [손절 1호가 추격정정(kt10002)] 손익분기(" + beText + ") 하회 · " + oldText + " → " + newText + " (" + CurrencyFormatter.formatDecimal(modQty) + "주)",
                persistToAudit: true
            )
            do {
                if let newOrderNo = try await orderExecutor.modifyOrder(
                    orderNumber: locked.orderNumber,
                    symbol: symbol,
                    quantity: modQty,
                    newPrice: targetModifyPrice
                ) {
                    await stateActor.completeOrderModification(
                        symbol: symbol,
                        newOrderNumber: newOrderNo,
                        newPrice: targetModifyPrice
                    )
                    journalService.appendLog(level: .trade, symbol: symbol, message: "✔️ 손절 지정가 정정 완료 (" + newText + ", 주문번호:" + newOrderNo + ")", persistToAudit: true)
                } else {
                    await stateActor.releaseOrderLock(for: symbol)
                }
            } catch {
                await stateActor.releaseOrderLock(for: symbol)
                journalService.appendLog(level: .error, symbol: symbol, message: "손절 지정가 정정 오류: " + error.localizedDescription, persistToAudit: true)
            }
        }
    }
    
    /// 주가 가격대별 한국거래소(KRX) 표준 호가 단위를 반환하는 헬퍼 메서드
    private func krxStandardTickUnit(for price: Int) -> Int {
        switch price {
        case ..<2_000: return 1
        case ..<5_000: return 5
        case ..<20_000: return 10
        case ..<50_000: return 50
        case ..<200_000: return 100
        case ..<500_000: return 500
        default: return 1_000
        }
    }
    
    // [OrderExecutionOrchestrator.swift - 블럭 7/14]
    /// 검증된 자동매매 매수 시그널에 대해 원자적 잠금 후 주문 접수(실전) 또는 즉시 체결(시뮬레이션)을 실행하는 메서드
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
                journalService.appendLog(level: .warning, symbol: symbol, message: blockReason, persistToAudit: false)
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
                    journalService.appendLog(level: .warning, symbol: symbol, message: msg, persistToAudit: false)
                }
                return
            }
            guard passesOrderBookDepthGuard(request) else { return }
            
            guard await stateActor.tryAcquireOrderLock(for: symbol) else { return }
            recentOrderDispatchTimestamp[symbol] = Date()
            journalService.appendLog(level: .signal, symbol: symbol, message: "매수 시그널 포착: " + reason, persistToAudit: false)
            
            // [OrderExecutionOrchestrator.swift - 블럭 8/14]
            let priceText = CurrencyFormatter.formatKRW(price)
            let qtyText = CurrencyFormatter.formatDecimal(quantity)
            journalService.appendLog(
                level: .trade,
                symbol: symbol,
                message: "📤 매수 주문 전송 (지정가 " + qtyText + "주 @ " + priceText + ", " + request.exchangeOption.rawValue + ")",
                persistToAudit: true
            )
            
            do {
                let result = try await orderExecutor.placeOrder(request)
                if result.isSuccess {
                    if isSimulationMode {
                        let holdings = await stateActor.getAllHoldings()
                        let nextQty = (holdings[symbol] ?? 0) + quantity
                        await stateActor.completeImmediateSimulationFill(symbol: symbol, updatedQuantity: nextQty)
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
                        journalService.appendLog(level: .trade, symbol: symbol, message: "매수 주문 체결 성공 (" + qtyText + "주 @ " + priceText + ")", persistToAudit: true)
                        TradeNotificationService.shared.notify(
                            category: .buyExecuted,
                            title: "📈 매수 체결: " + stockTitle,
                            body: qtyText + "주 @ " + priceText + " (" + reason + ")"
                        )
                        await refreshAccountSummary()
                    } else {
                        let resolvedOrderNo = result.orderNumber ?? ""
                        let openOrder = PendingAcceptedOrder(
                            orderNumber: resolvedOrderNo,
                            symbol: symbol,
                            side: .buy,
                            orderedQuantity: quantity,
                            cumulativeFilledQuantity: 0,
                            orderPrice: price,
                            isMakerLimitOrder: true,
                            isManualOrder: false,
                            reason: reason,
                            chartCandleTimestamp: tickTimestamp,
                            avgBuyPriceSnapshot: 0,
                            acceptedAt: Date()
                        )
                        await stateActor.registerAcceptedOpenOrder(openOrder)
                        let ordNoTag = resolvedOrderNo.isEmpty ? "" : " · 주문번호:" + resolvedOrderNo
                        journalService.appendLog(
                            level: .trade,
                            symbol: symbol,
                            message: "📩 매수 주문 접수 완료 (" + qtyText + "주 @ " + priceText + ordNoTag + ") - WS 체결통보(00) 대기중",
                            persistToAudit: true
                        )
                    }
                } else {
                    recentOrderDispatchTimestamp.removeValue(forKey: symbol)
                    await stateActor.releaseOrderLock(for: symbol)
                    journalService.appendLog(level: .error, symbol: symbol, message: "매수 주문 거부: " + result.message, persistToAudit: true)
                }
            } catch {
                recentOrderDispatchTimestamp.removeValue(forKey: symbol)
                await stateActor.releaseOrderLock(for: symbol)
                journalService.appendLog(level: .error, symbol: symbol, message: "매수 주문 오류: " + error.localizedDescription, persistToAudit: true)
            }
        }
    }
    
    // [OrderExecutionOrchestrator.swift - 블럭 9/14]
    /// 검증된 자동매매 매도 시그널에 대해 원자적 잠금 후 주문 접수(실전) 또는 즉시 체결(시뮬레이션)을 실행하는 메서드
    func executeAutoSellSignal(
        symbol: String,
        price: Int,
        reason: String,
        tickTimestamp: Date,
        onSellCompleted: () async -> Void
    ) async {
        let holdings = await stateActor.getAllHoldings()
        guard let currentQty = holdings[symbol], currentQty > 0 else { return }
        
        let built = await TradeRiskGuardEvaluator.buildValidatedOrderRequest(
            symbol: symbol,
            side: .sell,
            orderType: .limit,
            quantity: currentQty,
            price: price,
            isNXTExtendedSession: scheduler.isNXTExtendedSessionActive
        )
        guard let request = built.request else { return }
        guard passesOrderBookDepthGuard(request) else { return }
        guard await stateActor.tryAcquireOrderLock(for: symbol) else { return }
        
        let avgBuyPrice = accountSummary.holdings.first { $0.symbol == symbol }?.averageBuyPrice ?? price
        journalService.appendLog(level: .signal, symbol: symbol, message: "매도 시그널 포착: " + reason, persistToAudit: false)
        
        let priceText = CurrencyFormatter.formatKRW(price)
        let qtyText = CurrencyFormatter.formatDecimal(currentQty)
        journalService.appendLog(
            level: .trade,
            symbol: symbol,
            message: "📤 매도 주문 전송 (지정가 " + qtyText + "주 @ " + priceText + ", " + request.exchangeOption.rawValue + ")",
            persistToAudit: true
        )
        
        do {
            let result = try await orderExecutor.placeOrder(request)
            if result.isSuccess {
                if isSimulationMode {
                    await stateActor.completeImmediateSimulationFill(symbol: symbol, updatedQuantity: 0)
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
                    journalService.appendLog(level: .trade, symbol: symbol, message: "매도 주문 체결 성공 (" + qtyText + "주 @ " + priceText + ", 세후 " + pnlText + ")", persistToAudit: true)
                    TradeNotificationService.shared.notify(
                        category: netPnL >= 0 ? .sellProfitExecuted : .sellLossExecuted,
                        title: netPnL >= 0 ? "💰 익절 매도 체결: " + stockTitle : "📉 손절/청산 체결: " + stockTitle,
                        body: qtyText + "주 @ " + priceText + " · 세후손익 " + pnlText
                    )
                    await refreshAccountSummary()
                    await onSellCompleted()
                } else {
                    let resolvedOrderNo = result.orderNumber ?? ""
                    let openOrder = PendingAcceptedOrder(
                        orderNumber: resolvedOrderNo,
                        symbol: symbol,
                        side: .sell,
                        orderedQuantity: currentQty,
                        cumulativeFilledQuantity: 0,
                        orderPrice: price,
                        isMakerLimitOrder: true,
                        isManualOrder: false,
                        reason: reason,
                        chartCandleTimestamp: tickTimestamp,
                        avgBuyPriceSnapshot: avgBuyPrice,
                        acceptedAt: Date()
                    )
                    await stateActor.registerAcceptedOpenOrder(openOrder)
                    let ordNoTag = resolvedOrderNo.isEmpty ? "" : " · 주문번호:" + resolvedOrderNo
                    journalService.appendLog(
                        level: .trade,
                        symbol: symbol,
                        message: "📩 매도 주문 접수 완료 (" + qtyText + "주 @ " + priceText + ordNoTag + ") - WS 체결통보(00) 대기중",
                        persistToAudit: true
                    )
                }
            } else {
                await stateActor.releaseOrderLock(for: symbol)
                journalService.appendLog(level: .error, symbol: symbol, message: "매도 주문 거부: " + result.message, persistToAudit: true)
            }
        } catch {
            await stateActor.releaseOrderLock(for: symbol)
            journalService.appendLog(level: .error, symbol: symbol, message: "매도 주문 오류: " + error.localizedDescription, persistToAudit: true)
        }
    }
    
    // [OrderExecutionOrchestrator.swift - 블럭 10/14]
    /// 개별 종목 카드에서 지정가 또는 시장가 수동 매수·매도 주문을 원자적 잠금 후 실행하는 메서드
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
            journalService.appendLog(level: .warning, symbol: symbol, message: "수동 주문 거부: 주문 수량은 1주 이상이어야 합니다.", persistToAudit: false)
            return
        }
        
        let currentPrice = feedProcessor.latestKnownPrice(for: symbol) ?? price
        let effectivePrice = (orderType == .market) ? currentPrice : price
        guard effectivePrice > 0 else {
            journalService.appendLog(level: .warning, symbol: symbol, message: "수동 주문 거부: 유효한 주문 단가가 없습니다.", persistToAudit: false)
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
                    journalService.appendLog(level: .warning, symbol: symbol, message: "수동 매수 거부 (예수금 기준 미수차단): 주문금액 " + reqText + " > 계좌 예수금 " + depText, persistToAudit: false)
                    return
                }
            }
        } else {
            guard currentQty >= quantity else {
                journalService.appendLog(level: .warning, symbol: symbol, message: "수동 매도 거부: 매도 가능 보유수량(" + CurrencyFormatter.formatDecimal(currentQty) + "주) 부족", persistToAudit: false)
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
                journalService.appendLog(level: .warning, symbol: symbol, message: msg, persistToAudit: false)
            }
            return
        }
        guard passesOrderBookDepthGuard(request) else { return }
        
        guard await stateActor.tryAcquireOrderLock(for: symbol) else {
            journalService.appendLog(level: .warning, symbol: symbol, message: "수동 주문 보류: 이미 처리 중이거나 미체결 주문이 대기 중입니다.", persistToAudit: false)
            return
        }
        
        // [OrderExecutionOrchestrator.swift - 블럭 11/14]
        let isMakerLimit = (orderType == .limit || request.forceLimitOrder)
        let typeTag = orderType == .market ? "시장가" : "지정가"
        let sideTag = side == .buy ? "매수" : "매도"
        let reasonText = "수동 주문 (" + typeTag + ")"
        let candleTime = feedProcessor.latestTickTimestamp(for: symbol)
        let qtyStr = CurrencyFormatter.formatDecimal(quantity)
        let priceStr = CurrencyFormatter.formatKRW(effectivePrice)
        let avgBuySnapshot = accountSummary.holdings.first { $0.symbol == symbol }?.averageBuyPrice ?? effectivePrice
        
        journalService.appendLog(
            level: .trade,
            symbol: symbol,
            message: "📤 수동 " + sideTag + " 주문 전송 (" + typeTag + " " + qtyStr + "주 @ " + priceStr + ", " + request.exchangeOption.rawValue + ")",
            persistToAudit: true
        )
        
        do {
            let result = try await orderExecutor.placeOrder(request)
            if result.isSuccess {
                if isSimulationMode {
                    let filledPrice = result.executedPrice > 0 ? result.executedPrice : effectivePrice
                    let stockTitle = nameResolver.displayName(for: symbol)
                    let priceText = CurrencyFormatter.formatKRW(filledPrice)
                    let qtyText = CurrencyFormatter.formatDecimal(quantity)
                    
                    if side == .buy {
                        await stateActor.completeImmediateSimulationFill(symbol: symbol, updatedQuantity: currentQty + quantity)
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
                        journalService.appendLog(level: .trade, symbol: symbol, message: "👆 수동 매수 체결 (" + typeTag + " " + qtyText + "주 @ " + priceText + ")", persistToAudit: true)
                        TradeNotificationService.shared.notify(
                            category: .buyExecuted,
                            title: "📈 수동 매수 체결: " + stockTitle,
                            body: typeTag + " " + qtyText + "주 @ " + priceText
                        )
                    } else {
                        await stateActor.completeImmediateSimulationFill(symbol: symbol, updatedQuantity: max(0, currentQty - quantity))
                        let netPnL = recordSellExecution(
                            symbol: symbol,
                            quantity: quantity,
                            sellPrice: filledPrice,
                            avgBuyPrice: avgBuySnapshot,
                            isMakerLimitOrder: isMakerLimit,
                            reason: reasonText,
                            chartCandleTimestamp: candleTime
                        )
                        let pnlText = CurrencyFormatter.formatSignedKRW(netPnL)
                        journalService.appendLog(level: .trade, symbol: symbol, message: "👆 수동 매도 체결 (" + typeTag + " " + qtyText + "주 @ " + priceText + ", 세후 " + pnlText + ")", persistToAudit: true)
                        TradeNotificationService.shared.notify(
                            category: netPnL >= 0 ? .sellProfitExecuted : .sellLossExecuted,
                            title: netPnL >= 0 ? "💰 수동 매도 익절: " + stockTitle : "📉 수동 매도 청산: " + stockTitle,
                            body: typeTag + " " + qtyText + "주 @ " + priceText + " · 세후손익 " + pnlText
                        )
                    }
                    await refreshAccountSummary()
                    if side == .sell {
                        await onSellCompleted()
                    }
                    // [OrderExecutionOrchestrator.swift - 블럭 12/14]
                } else {
                    let resolvedOrderNo = result.orderNumber ?? ""
                    let openOrder = PendingAcceptedOrder(
                        orderNumber: resolvedOrderNo,
                        symbol: symbol,
                        side: side,
                        orderedQuantity: quantity,
                        cumulativeFilledQuantity: 0,
                        orderPrice: effectivePrice,
                        isMakerLimitOrder: isMakerLimit,
                        isManualOrder: true,
                        reason: reasonText,
                        chartCandleTimestamp: candleTime,
                        avgBuyPriceSnapshot: avgBuySnapshot,
                        acceptedAt: Date()
                    )
                    await stateActor.registerAcceptedOpenOrder(openOrder)
                    let ordNoTag = resolvedOrderNo.isEmpty ? "" : " · 주문번호:" + resolvedOrderNo
                    journalService.appendLog(
                        level: .trade,
                        symbol: symbol,
                        message: "📩 수동 " + sideTag + " 주문 접수 완료 (" + typeTag + " " + qtyStr + "주 @ " + priceStr + ordNoTag + ") - WS 체결통보(00) 대기중",
                        persistToAudit: true
                    )
                }
            } else {
                await stateActor.releaseOrderLock(for: symbol)
                journalService.appendLog(level: .error, symbol: symbol, message: "수동 주문 거부: " + result.message, persistToAudit: true)
            }
        } catch {
            await stateActor.releaseOrderLock(for: symbol)
            journalService.appendLog(level: .error, symbol: symbol, message: "수동 주문 오류: " + error.localizedDescription, persistToAudit: true)
        }
    }
    // [OrderExecutionOrchestrator.swift - 블럭 13/14]
    /// 현재 보유 중인 모든 포지션을 시장가 일괄 매도 청산하는 메서드
    func liquidateAllPositions() async {
        journalService.appendLog(level: .warning, message: "보유 종목 일괄 시장가 청산 시작", persistToAudit: true)
        let holdings = await stateActor.getAllHoldings()
        let exchangeOpt = SystemSettingsStore.current.exchangeOption
        for (symbol, quantity) in holdings where quantity > 0 {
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
            guard passesOrderBookDepthGuard(request) else { continue }
            guard await stateActor.tryAcquireOrderLock(for: symbol) else { continue }
            journalService.appendLog(
                level: .trade,
                symbol: symbol,
                message: "📤 일괄 청산 매도 주문 전송 (시장가 " + CurrencyFormatter.formatDecimal(quantity) + "주, " + exchangeOpt.rawValue + ")",
                persistToAudit: true
            )
            do {
                let result = try await orderExecutor.placeOrder(request)
                if result.isSuccess {
                    if isSimulationMode {
                        await stateActor.completeImmediateSimulationFill(symbol: symbol, updatedQuantity: 0)
                        recordSellExecution(
                            symbol: symbol,
                            quantity: quantity,
                            sellPrice: estSellPrice,
                            avgBuyPrice: avgBuyPrice,
                            isMakerLimitOrder: false,
                            reason: "일괄 시장가 청산",
                            chartCandleTimestamp: candleTime
                        )
                        await refreshAccountSummary()
                        journalService.appendLog(level: .trade, symbol: symbol, message: "일괄 청산 체결 완료 (" + CurrencyFormatter.formatDecimal(quantity) + "주)", persistToAudit: true)
                    } else {
                        let resolvedOrderNo = result.orderNumber ?? ""
                        let openOrder = PendingAcceptedOrder(
                            orderNumber: resolvedOrderNo,
                            symbol: symbol,
                            side: .sell,
                            orderedQuantity: quantity,
                            cumulativeFilledQuantity: 0,
                            orderPrice: estSellPrice,
                            isMakerLimitOrder: false,
                            isManualOrder: false,
                            reason: "일괄 시장가 청산",
                            chartCandleTimestamp: candleTime,
                            avgBuyPriceSnapshot: avgBuyPrice,
                            acceptedAt: Date()
                        )
                        await stateActor.registerAcceptedOpenOrder(openOrder)
                        let ordNoTag = resolvedOrderNo.isEmpty ? "" : " · 주문번호:" + resolvedOrderNo
                        journalService.appendLog(level: .trade, symbol: symbol, message: "📩 일괄 청산 주문 접수 완료" + ordNoTag + " - WS 체결통보(00) 대기중", persistToAudit: true)
                    }
                } else {
                    await stateActor.releaseOrderLock(for: symbol)
                    journalService.appendLog(level: .error, symbol: symbol, message: "일괄 청산 실패: " + result.message, persistToAudit: true)
                }
            } catch {
                await stateActor.releaseOrderLock(for: symbol)
                journalService.appendLog(level: .error, symbol: symbol, message: "일괄 청산 통신 오류: " + error.localizedDescription, persistToAudit: true)
            }
        }
    }
    // [OrderExecutionOrchestrator.swift - 블럭 14/14]
    private func passesOrderBookDepthGuard(_ request: OrderRequest) -> Bool {
        switch OrderBookDepthGuard.evaluate(
            request: request,
            tick: feedProcessor.latestOrderBookTick(for: request.symbol)
        ) {
        case .allowed:
            return true
        case .blocked(let reason):
            journalService.appendLog(
                level: .warning,
                symbol: request.symbol,
                message: reason,
                persistToAudit: false
            )
            return false
        }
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
