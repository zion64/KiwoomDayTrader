// [OrderConcurrencyAndTickMaintenanceTests.swift - 블럭 1/4]
// ============================================================================
// 파일명: OrderConcurrencyAndTickMaintenanceTests.swift
// 설명: TradingStateActor 원자적 주문 잠금 동시성, 미체결 매수 2호가 취소(kt10003), 손절 1호가 정정(kt10002) 및 WS 00 체결 동기화 검증 XCTest 모듈
// 변경이력:
// 1. 2026-12-30 07:35, 핵심 주문 동시성 및 호가 기반 미체결 관리 회귀 테스트 5종 초기 구현
// ============================================================================

import XCTest
@testable import KiwoomDayTrader

/// 테스트용 스파이 주문 실행기 (placeOrder · modifyOrder · cancelOrder 호출 이력 추적)
actor SpyOrderExecutor: OrderExecutingProtocol {
    struct ModifyCall: Equatable {
        let orderNumber: String
        let symbol: String
        let quantity: Int
        let newPrice: Int
    }
    
    struct CancelCall: Equatable {
        let orderNumber: String
        let symbol: String
        let quantity: Int
    }
    
    private(set) var placedRequests: [OrderRequest] = []
    private(set) var modifyCalls: [ModifyCall] = []
    private(set) var cancelCalls: [CancelCall] = []
    var nextAcceptedOrderNumber: String = "ORD-1001"
    var nextModifiedOrderNumber: String = "ORD-1002"
    
    func placeOrder(_ request: OrderRequest) async throws -> OrderResult {
        placedRequests.append(request)
        return OrderResult(
            isSuccess: true,
            orderNumber: nextAcceptedOrderNumber,
            symbol: request.symbol,
            side: request.side,
            executedQuantity: request.quantity,
            executedPrice: request.price,
            message: "접수완료"
        )
    }
    
    func modifyOrder(orderNumber: String, symbol: String, quantity: Int, newPrice: Int) async throws -> String? {
        modifyCalls.append(ModifyCall(orderNumber: orderNumber, symbol: symbol, quantity: quantity, newPrice: newPrice))
        return nextModifiedOrderNumber
    }
    
    func cancelOrder(orderNumber: String, symbol: String, quantity: Int) async throws -> Bool {
        cancelCalls.append(CancelCall(orderNumber: orderNumber, symbol: symbol, quantity: quantity))
        return true
    }
}

// [OrderConcurrencyAndTickMaintenanceTests.swift - 블럭 2/4]
/// 테스트용 고정 계좌 잔고 스텁 클라이언트
actor StubAccountClient: AccountQueryingProtocol {
    var stubSummary: AccountSummary
    
    init(summary: AccountSummary) {
        self.stubSummary = summary
    }
    
    func fetchAccountSummary() async throws -> AccountSummary {
        return stubSummary
    }
}

/// 원자적 주문 잠금 및 호가 기반 미체결 관리 단위 테스트 스위트
@MainActor
final class OrderConcurrencyAndTickMaintenanceTests: XCTestCase {
    
    /// 테스트용 OrderExecutionOrchestrator 및 협력 객체 조립 헬퍼 메서드
    private func makeTestHarness(
        holdings: [HoldingPosition] = [],
        deposit: Int = 10_000_000
    ) async -> (
        orchestrator: OrderExecutionOrchestrator,
        stateActor: TradingStateActor,
        spyExecutor: SpyOrderExecutor,
        journalService: TradingJournalAndAuditService
    ) {
        let stateActor = TradingStateActor()
        await stateActor.syncHoldings(from: holdings)
        
        let spyExecutor = SpyOrderExecutor()
        let stubAccount = StubAccountClient(
            summary: AccountSummary(
                depositAmount: deposit,
                totalPurchaseAmount: holdings.reduce(0) { $0 + $1.totalPurchaseAmount },
                totalEvaluationAmount: holdings.reduce(0) { $0 + $1.totalEvaluationAmount },
                totalProfitLossAmount: 0,
                totalProfitLossRate: 0,
                holdings: holdings
            )
        )
        let nameResolver = StockNameResolver(stockInfoClient: nil, stockListClient: nil, isSimulationMode: false)
        nameResolver.registerKnownNames(["005930": "삼성전자"])
        
        let strategyEngine = BasketStrategyEngine(
            initialSymbols: ["005930"],
            strategy: PriceDefenseMomentumStrategy(),
            stateActor: stateActor
        )
        let journalService = TradingJournalAndAuditService(
            nameResolver: nameResolver,
            journalExporter: TradeJournalExporter(),
            isSimulationMode: false
        )
        let feedProcessor = MarketFeedBatchProcessor(
            strategyEngine: strategyEngine,
            minuteChartClient: nil,
            nameResolver: nameResolver
        )
        let scheduler = MarketScheduler(stateActor: stateActor, isSimulationOverride: false)
        
        let orchestrator = OrderExecutionOrchestrator(
            orderExecutor: spyExecutor,
            accountClient: stubAccount,
            strategyEngine: strategyEngine,
            stateActor: stateActor,
            nameResolver: nameResolver,
            journalService: journalService,
            feedProcessor: feedProcessor,
            scheduler: scheduler,
            isSimulationMode: false
        )
        await orchestrator.refreshAccountSummary()
        return (orchestrator, stateActor, spyExecutor, journalService)
    }
    
    // [OrderConcurrencyAndTickMaintenanceTests.swift - 블럭 3/4]
    /// 1. 동시에 20개 태스크가 동일 종목 주문 락을 요청할 때 오직 1개만 성공하는지 검증
    func testAtomicOrderLockConcurrency() async {
        let stateActor = TradingStateActor()
        
        let acquiredCount = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<20 {
                group.addTask {
                    await stateActor.tryAcquireOrderLock(for: "005930")
                }
            }
            var success = 0
            for await result in group where result {
                success += 1
            }
            return success
        }
        
        XCTAssertEqual(acquiredCount, 1, "동시 다발 호출 시 단 1개의 주문 락만 획득되어야 합니다.")
        let canOrderAfterLock = await stateActor.canExecuteOrder(for: "005930")
        XCTAssertFalse(canOrderAfterLock, "잠금 획득 후에는 추가 주문이 차단되어야 합니다.")
    }
    
    /// 2. 미체결 지정가 매수가 주문가+2호가 이상 상승 이탈 시 정정 없이 즉시 취소(kt10003)되는지 검증
    func testBuyOrderCanceledAtTwoTicksAboveWithoutModify() async {
        let harness = await makeTestHarness()
        let openBuy = PendingAcceptedOrder(
            orderNumber: "BUY-001",
            symbol: "005930",
            side: .buy,
            orderedQuantity: 10,
            cumulativeFilledQuantity: 0,
            orderPrice: 70_000,
            isMakerLimitOrder: true,
            isManualOrder: false,
            reason: "돌파 매수",
            chartCandleTimestamp: Date(),
            avgBuyPriceSnapshot: 0,
            acceptedAt: Date()
        )
        await harness.stateActor.registerAcceptedOpenOrder(openBuy)
        
        // +1호가(70,100원)에서는 아직 취소되지 않고 유지되어야 함
        await harness.orchestrator.manageOpenOrderOnTickPrice(symbol: "005930", currentPrice: 70_100)
        let cancelAfterOneTick = await harness.spyExecutor.cancelCalls
        XCTAssertTrue(cancelAfterOneTick.isEmpty, "1호가 상승까지는 취소되지 않아야 합니다.")
        
        // +2호가(70,200원) 도달 시 정정 없이 즉시 취소(kt10003) 실행 및 잠금 해제
        await harness.orchestrator.manageOpenOrderOnTickPrice(symbol: "005930", currentPrice: 70_200)
        let cancelAfterTwoTicks = await harness.spyExecutor.cancelCalls
        let modifyCalls = await harness.spyExecutor.modifyCalls
        
        XCTAssertEqual(cancelAfterTwoTicks.count, 1, "2호가 이상 상승 시 즉시 취소주문(kt10003)이 호출되어야 합니다.")
        XCTAssertEqual(cancelAfterTwoTicks.first?.orderNumber, "BUY-001")
        XCTAssertEqual(cancelAfterTwoTicks.first?.quantity, 10)
        XCTAssertTrue(modifyCalls.isEmpty, "미체결 매수 이탈 시에는 절대 정정주문을 보내지 않아야 합니다.")
        
        let remainingOpen = await harness.stateActor.openOrder(for: "005930")
        XCTAssertNil(remainingOpen, "취소 완료 후 미체결 대기 상태가 해제되어야 합니다.")
    }
    
    // [OrderConcurrencyAndTickMaintenanceTests.swift - 블럭 4/4]
    /// 3. 손익분기점 아래 손절 지정가 매도 미체결 시 현재가 1호가 아래로 즉시 정정(kt10002)되는지 검증
    func testStopLossSellModifiedOneTickBelowCurrentPrice() async {
        let holding = HoldingPosition(
            symbol: "005930",
            symbolName: "삼성전자",
            quantity: 10,
            averageBuyPrice: 70_000,
            currentPrice: 69_500
        )
        let harness = await makeTestHarness(holdings: [holding])
        
        let openStopLossSell = PendingAcceptedOrder(
            orderNumber: "SELL-001",
            symbol: "005930",
            side: .sell,
            orderedQuantity: 10,
            cumulativeFilledQuantity: 0,
            orderPrice: 69_600,
            isMakerLimitOrder: true,
            isManualOrder: false,
            reason: "손절 청산",
            chartCandleTimestamp: Date(),
            avgBuyPriceSnapshot: 70_000,
            acceptedAt: Date()
        )
        await harness.stateActor.registerAcceptedOpenOrder(openStopLossSell)
        
        // 손익분기점(70,000원대) 아래인 69,500원으로 하락 시 -> 현재가 1호가 아래인 69,400원으로 정정
        await harness.orchestrator.manageOpenOrderOnTickPrice(symbol: "005930", currentPrice: 69_500)
        
        let modifyCalls = await harness.spyExecutor.modifyCalls
        let cancelCalls = await harness.spyExecutor.cancelCalls
        XCTAssertEqual(modifyCalls.count, 1, "손익분기점 아래 손절 매도 미체결 시 즉시 1호가 아래 정정주문이 호출되어야 합니다.")
        XCTAssertEqual(modifyCalls.first?.newPrice, 69_400, "현재가 69,500원의 1호가 아래인 69,400원으로 정정되어야 합니다.")
        XCTAssertTrue(cancelCalls.isEmpty)
        
        let updatedOpen = await harness.stateActor.openOrder(for: "005930")
        XCTAssertEqual(updatedOpen?.orderPrice, 69_400)
        XCTAssertEqual(updatedOpen?.orderNumber, "ORD-1002")
    }
    
    /// 4. 손익분기점 위 익절 지정가 매도 미체결 시 강제 정정·취소 없이 기존 익절 알고리즘을 유지하는지 검증
    func testTakeProfitSellAboveBreakEvenNotModified() async {
        let holding = HoldingPosition(
            symbol: "005930",
            symbolName: "삼성전자",
            quantity: 10,
            averageBuyPrice: 70_000,
            currentPrice: 71_200
        )
        let harness = await makeTestHarness(holdings: [holding])
        
        let openTakeProfitSell = PendingAcceptedOrder(
            orderNumber: "SELL-TP-001",
            symbol: "005930",
            side: .sell,
            orderedQuantity: 10,
            cumulativeFilledQuantity: 0,
            orderPrice: 71_500,
            isMakerLimitOrder: true,
            isManualOrder: false,
            reason: "목표가 익절",
            chartCandleTimestamp: Date(),
            avgBuyPriceSnapshot: 70_000,
            acceptedAt: Date()
        )
        await harness.stateActor.registerAcceptedOpenOrder(openTakeProfitSell)
        
        await harness.orchestrator.manageOpenOrderOnTickPrice(symbol: "005930", currentPrice: 71_200)
        
        let modifyCalls = await harness.spyExecutor.modifyCalls
        let cancelCalls = await harness.spyExecutor.cancelCalls
        XCTAssertTrue(modifyCalls.isEmpty, "손익분기점 위 익절 구간에서는 강제 정정하지 않아야 합니다.")
        XCTAssertTrue(cancelCalls.isEmpty, "손익분기점 위 익절 구간에서는 강제 취소하지 않아야 합니다.")
    }
    
    /// 5. WS 체결통보(00) 부분체결(3주) -> 전량체결(10주) 수신 시 순수 체결 델타(3주 -> 7주)만 정확히 매매일지에 기록되는지 검증
    func testPartialAndFullExecutionFillDeltaSync() async {
        let harness = await makeTestHarness()
        let openBuy = PendingAcceptedOrder(
            orderNumber: "ORD-1001",
            symbol: "005930",
            side: .buy,
            orderedQuantity: 10,
            cumulativeFilledQuantity: 0,
            orderPrice: 70_000,
            isMakerLimitOrder: true,
            isManualOrder: false,
            reason: "눌림목 매수",
            chartCandleTimestamp: Date(),
            avgBuyPriceSnapshot: 0,
            acceptedAt: Date()
        )
        await harness.stateActor.registerAcceptedOpenOrder(openBuy)
        
        // 1차 부분체결 3주 수신
        let partialNotice = OrderExecutionNotice(
            noticeType: "00",
            orderNumber: "ORD-1001",
            symbol: "005930",
            stockName: "삼성전자",
            side: .buy,
            filledQuantity: 3,
            filledPrice: 70_000,
            holdingQuantity: 3,
            averageBuyPrice: 70_000,
            availableDeposit: 9_790_000,
            timestamp: Date()
        )
        await harness.orchestrator.handleExecutionNotice(partialNotice)
        XCTAssertEqual(harness.journalService.executionRecords.count, 1)
        XCTAssertEqual(harness.journalService.executionRecords.last?.quantity, 3)
        let stillOpen = await harness.stateActor.openOrder(for: "005930")
        XCTAssertEqual(stillOpen?.remainingQuantity, 7)
        
        // 2차 누적체결 10주(신규 7주) 수신 -> 전량 체결 완료 및 잠금 해제
        let fullNotice = OrderExecutionNotice(
            noticeType: "00",
            orderNumber: "ORD-1001",
            symbol: "005930",
            stockName: "삼성전자",
            side: .buy,
            filledQuantity: 10,
            filledPrice: 70_000,
            holdingQuantity: 10,
            averageBuyPrice: 70_000,
            availableDeposit: 9_300_000,
            timestamp: Date()
        )
        await harness.orchestrator.handleExecutionNotice(fullNotice)
        XCTAssertEqual(harness.journalService.executionRecords.count, 2)
        XCTAssertEqual(harness.journalService.executionRecords.last?.quantity, 7)
        let closedOrder = await harness.stateActor.openOrder(for: "005930")
        XCTAssertNil(closedOrder, "전량 체결 완료 후에는 미체결 잠금이 해제되어야 합니다.")
    }
}

