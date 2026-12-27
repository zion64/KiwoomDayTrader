// ============================================================================
// 파일명: RateLimitedOrderExecutor.swift
// 설명: 매도·취소 주문은 최우선(.criticalSell), 매수 주문은 일반(.normalBuy) 우선순위로 ApiRateLimiter 슬롯을 획득하는 데코레이터 모듈
// 변경이력:
// 1. 2026-12-25 14:20, 유량 제한 보호기 적용 주문 실행 데코레이터 구현
// 2. 2026-12-27 09:25, 매도 주문(.sell) 및 주문 취소는 .criticalSell, 매수 주문(.buy)은 .normalBuy 우선순위 적용
// ============================================================================

import Foundation

/// 우선순위 유량 제한 보호기가 적용된 주문 실행 데코레이터 구조체
struct RateLimitedOrderExecutor: OrderExecutingProtocol {
    private let wrappedExecutor: OrderExecutingProtocol
    private let rateLimiter: RateLimitingProtocol
    
    init(wrappedExecutor: OrderExecutingProtocol, rateLimiter: RateLimitingProtocol) {
        self.wrappedExecutor = wrappedExecutor
        self.rateLimiter = rateLimiter
    }
    
    /// 매도 주문은 최우선(.criticalSell), 매수 주문은 일반(.normalBuy) 우선순위로 슬롯을 획득해 주문을 전송하는 메서드
    func placeOrder(_ request: OrderRequest) async throws -> OrderResult {
        let priority: ApiRequestPriority = (request.side == .sell) ? .criticalSell : .normalBuy
        try await rateLimiter.acquireSlot(priority: priority)
        return try await wrappedExecutor.placeOrder(request)
    }
    
    /// 미체결 주문 취소는 최우선(.criticalSell) 우선순위로 슬롯을 획득해 전달하는 메서드
    func cancelOrder(orderNumber: String, symbol: String, quantity: Int) async throws -> Bool {
        try await rateLimiter.acquireSlot(priority: .criticalSell)
        return try await wrappedExecutor.cancelOrder(
            orderNumber: orderNumber,
            symbol: symbol,
            quantity: quantity
        )
    }
}
