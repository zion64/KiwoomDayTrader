// ============================================================================
// 파일명: RateLimitedOrderExecutor.swift
// 생성일시: 2026-12-25 14:20:00
// 설명: 기존 주문 실행기를 감싸 모든 주문 및 취소 요청 전에 ApiRateLimiter 슬롯을 획득하도록 강제하는 데코레이터 미들웨어 모듈
// ============================================================================

import Foundation

/// 유량 제한(Rate Limit) 보호기가 적용된 주문 실행 데코레이터 구조체
struct RateLimitedOrderExecutor: OrderExecutingProtocol {
    private let wrappedExecutor: OrderExecutingProtocol
    private let rateLimiter: RateLimitingProtocol
    
    init(wrappedExecutor: OrderExecutingProtocol, rateLimiter: RateLimitingProtocol) {
        self.wrappedExecutor = wrappedExecutor
        self.rateLimiter = rateLimiter
    }
    
    /// 유량 제한 슬롯을 획득한 후 하위 주문 실행기로 매수·매도 주문을 전달하는 메서드
    func placeOrder(_ request: OrderRequest) async throws -> OrderResult {
        try await rateLimiter.acquireSlot()
        return try await wrappedExecutor.placeOrder(request)
    }
    
    /// 유량 제한 슬롯을 획득한 후 하위 주문 실행기로 주문 취소 요청을 전달하는 메서드
    func cancelOrder(orderNumber: String, symbol: String, quantity: Int) async throws -> Bool {
        try await rateLimiter.acquireSlot()
        return try await wrappedExecutor.cancelOrder(
            orderNumber: orderNumber,
            symbol: symbol,
            quantity: quantity
        )
    }
}
