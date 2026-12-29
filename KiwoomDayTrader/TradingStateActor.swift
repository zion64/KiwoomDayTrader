// [TradingStateActor.swift - 블럭 1/3]
// ============================================================================
// 파일명: TradingStateActor.swift
// 설명: 원자적 주문 잠금(tryAcquireOrderLock), 미체결 접수 주문(PendingAcceptedOrder) 추적, 호가 정정(kt10002)·취소(kt10003) 상태 및 체결 통보 확정 액터 모듈
// 변경이력:
// 1. 2026-12-25 14:24, 종목별 보유 수량, 중복 주문 방지 잠금(Lock), 긴급 정지 상태 관리 액터 초기 구현
// 2. 2026-12-29 23:25, canExecuteOrder+lockSymbol 비원자적 경쟁 상태 해소(tryAcquireOrderLock) 및 주문 접수 vs 실제 체결(00/04) 상태 분리
// 3. 2026-12-29 23:41, 전략 평가 사전 필터링용 읽기 전용 canExecuteOrder(for:) 복원(실제 주문 발주 시 tryAcquireOrderLock으로 원자적 잠금)
// 4. 2026-12-30 01:46, 미체결 지정가 매수 2호가 이탈 취소(kt10003) 및 손익분기점 아래 손절 지정가 1호가 추격 정정(kt10002) 상태 관리 추가
// ============================================================================

import Foundation

/// 거래소에 접수되었으나 아직 전량 체결되지 않은 미체결 주문 메타데이터 구조체
nonisolated struct PendingAcceptedOrder: Sendable, Equatable {
    let orderNumber: String
    let symbol: String
    let side: OrderRequest.Side
    let orderedQuantity: Int
    let cumulativeFilledQuantity: Int
    let orderPrice: Int
    let isMakerLimitOrder: Bool
    let isManualOrder: Bool
    let reason: String
    let chartCandleTimestamp: Date?
    let avgBuyPriceSnapshot: Int
    let acceptedAt: Date
    
    var remainingQuantity: Int {
        max(0, orderedQuantity - cumulativeFilledQuantity)
    }
}

/// 매매 포지션, 원자적 주문 동시성 잠금 및 미체결 접수 주문 상태를 관리하는 액터
actor TradingStateActor {
    private var holdingQuantities: [String: Int] = [:]
    private var inFlightOrderSymbols: Set<String> = []
    private var openOrdersBySymbol: [String: PendingAcceptedOrder] = [:]
    private var isKillSwitchActive: Bool = false
    
    /// 전략 시그널 평가 전 긴급정지·통신중·미체결 주문 여부를 사전 확인하는 읽기 전용 헬퍼 메서드
    func canExecuteOrder(for symbol: String) -> Bool {
        guard !isKillSwitchActive else { return false }
        guard !inFlightOrderSymbols.contains(symbol) else { return false }
        return openOrdersBySymbol[symbol] == nil
    }
    
    /// 긴급정지·통신중·미체결 주문 존재 여부를 단일 원자적 연산으로 검사하고 즉시 잠금을 획득하는 메서드
    func tryAcquireOrderLock(for symbol: String) -> Bool {
        guard !isKillSwitchActive else { return false }
        guard !inFlightOrderSymbols.contains(symbol) else { return false }
        guard openOrdersBySymbol[symbol] == nil else { return false }
        inFlightOrderSymbols.insert(symbol)
        return true
    }
    
    /// 주문 요청 전송 실패 또는 거부 시 통신 잠금을 즉시 해제하는 메서드
    func releaseOrderLock(for symbol: String) {
        inFlightOrderSymbols.remove(symbol)
    }
    // [TradingStateActor.swift - 블럭 2/3]
    /// 시뮬레이션 모드 즉시 체결 완료 시 통신 잠금을 해제하고 보유 수량을 갱신하는 메서드
    func completeImmediateSimulationFill(symbol: String, updatedQuantity: Int) {
        inFlightOrderSymbols.remove(symbol)
        openOrdersBySymbol.removeValue(forKey: symbol)
        holdingQuantities[symbol] = max(0, updatedQuantity)
    }
    
    /// 실전·모의투자에서 REST 주문 접수 성공 시 보유 수량은 변경하지 않고 미체결 대기 주문으로 등록하는 메서드
    func registerAcceptedOpenOrder(_ order: PendingAcceptedOrder) {
        inFlightOrderSymbols.remove(order.symbol)
        openOrdersBySymbol[order.symbol] = order
    }
    
    /// 특정 종목에 현재 미체결 대기 중인 주문 정보를 조회하는 메서드
    func openOrder(for symbol: String) -> PendingAcceptedOrder? {
        return openOrdersBySymbol[symbol]
    }
    
    /// 미체결 주문에 대해 정정(kt10002) 또는 취소(kt10003) REST 통신을 시작하기 위한 원자적 잠금을 획득하는 메서드
    func tryBeginOrderMaintenance(for symbol: String) -> PendingAcceptedOrder? {
        guard !inFlightOrderSymbols.contains(symbol),
              let openOrder = openOrdersBySymbol[symbol],
              openOrder.remainingQuantity > 0,
              !openOrder.orderNumber.isEmpty else {
            return nil
        }
        inFlightOrderSymbols.insert(symbol)
        return openOrder
    }
    
    /// 정정주문(kt10002) 성공 시 새 주문번호와 새 지정가 단가로 미체결 주문을 원자적으로 갱신하고 통신 잠금을 해제하는 메서드
    func completeOrderModification(symbol: String, newOrderNumber: String, newPrice: Int) {
        inFlightOrderSymbols.remove(symbol)
        guard let existing = openOrdersBySymbol[symbol] else { return }
        openOrdersBySymbol[symbol] = PendingAcceptedOrder(
            orderNumber: newOrderNumber,
            symbol: existing.symbol,
            side: existing.side,
            orderedQuantity: existing.orderedQuantity,
            cumulativeFilledQuantity: existing.cumulativeFilledQuantity,
            orderPrice: newPrice,
            isMakerLimitOrder: existing.isMakerLimitOrder,
            isManualOrder: existing.isManualOrder,
            reason: existing.reason,
            chartCandleTimestamp: existing.chartCandleTimestamp,
            avgBuyPriceSnapshot: existing.avgBuyPriceSnapshot,
            acceptedAt: existing.acceptedAt
        )
    }
    
    /// 취소주문(kt10003) 성공 시 미체결 대기 주문을 제거하고 신규 주문 잠금을 완전히 해제하는 메서드
    func completeOrderCancellation(for symbol: String) {
        inFlightOrderSymbols.remove(symbol)
        openOrdersBySymbol.removeValue(forKey: symbol)
    }
    // [TradingStateActor.swift - 블럭 3/3]
    /// WebSocket 체결통보(00) 수신 시 이번 이벤트의 순수 신규 체결 수량(델타)을 계산하고 전량 체결 시 미체결 잠금을 해제하는 메서드
    func consumeExecutionFillDelta(
        symbol: String,
        orderNumber: String,
        reportedFilledQuantity: Int
    ) -> (deltaQuantity: Int, matchedOrder: PendingAcceptedOrder?, isFullyFilled: Bool) {
        guard let existing = openOrdersBySymbol[symbol] else {
            return (max(0, reportedFilledQuantity), nil, true)
        }
        if !orderNumber.isEmpty, !existing.orderNumber.isEmpty, orderNumber != existing.orderNumber {
            return (max(0, reportedFilledQuantity), nil, false)
        }
        
        let clampedCumulative = min(existing.orderedQuantity, max(existing.cumulativeFilledQuantity, reportedFilledQuantity))
        let delta = max(0, clampedCumulative - existing.cumulativeFilledQuantity)
        let isCompleted = clampedCumulative >= existing.orderedQuantity
        
        if isCompleted {
            openOrdersBySymbol.removeValue(forKey: symbol)
        } else {
            openOrdersBySymbol[symbol] = PendingAcceptedOrder(
                orderNumber: existing.orderNumber,
                symbol: existing.symbol,
                side: existing.side,
                orderedQuantity: existing.orderedQuantity,
                cumulativeFilledQuantity: clampedCumulative,
                orderPrice: existing.orderPrice,
                isMakerLimitOrder: existing.isMakerLimitOrder,
                isManualOrder: existing.isManualOrder,
                reason: existing.reason,
                chartCandleTimestamp: existing.chartCandleTimestamp,
                avgBuyPriceSnapshot: existing.avgBuyPriceSnapshot,
                acceptedAt: existing.acceptedAt
            )
        }
        return (delta, existing, isCompleted)
    }
    
    /// 세션 종료 또는 수동 계좌 동기화 시 오래된 미체결 잠금을 초기화하는 메서드
    func clearAllOpenOrders() {
        inFlightOrderSymbols.removeAll()
        openOrdersBySymbol.removeAll()
    }
    
    /// 실제 계좌 조회 결과(HoldingPosition 목록)를 기준으로 내부 보유 수량 상태를 일괄 동기화하는 메서드
    func syncHoldings(from positions: [HoldingPosition]) {
        var synced: [String: Int] = [:]
        for pos in positions where pos.quantity > 0 {
            synced[pos.symbol] = pos.quantity
        }
        self.holdingQuantities = synced
    }
    
    /// 현재 보유 수량이 1주 이상인 모든 종목 코드와 수량을 반환하는 메서드
    func getAllHoldings() -> [String: Int] {
        return holdingQuantities.filter { $0.value > 0 }
    }
    
    /// 긴급 정지(Kill Switch) 활성화 상태를 변경하는 메서드
    func setKillSwitch(_ active: Bool) {
        isKillSwitchActive = active
    }
}
