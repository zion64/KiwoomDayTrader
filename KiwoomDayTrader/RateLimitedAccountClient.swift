// ============================================================================
// 파일명: RateLimitedAccountClient.swift
// 설명: 계좌 평가현황 조회 요청 전 후순위(.backgroundQuery)로 ApiRateLimiter 슬롯을 획득하여 매도·매수 주문을 방해하지 않는 데코레이터 모듈
// 변경이력:
// 1. 2026-12-25 14:24, 유량 제한 보호기 적용 계좌 조회 데코레이터 구현
// 2. 2026-12-27 09:25, 조회 요청이 긴급 청산 매도나 신규 매수를 지연시키지 않도록 .backgroundQuery 우선순위 명시
// ============================================================================

import Foundation

/// 우선순위 유량 제한 보호기가 적용된 계좌 조회 데코레이터 구조체
struct RateLimitedAccountClient: AccountQueryingProtocol {
    private let wrappedClient: AccountQueryingProtocol
    private let rateLimiter: RateLimitingProtocol
    
    init(wrappedClient: AccountQueryingProtocol, rateLimiter: RateLimitingProtocol) {
        self.wrappedClient = wrappedClient
        self.rateLimiter = rateLimiter
    }
    
    /// 후순위(.backgroundQuery)로 유량 제한 슬롯을 획득한 후 하위 계좌 조회 클라이언트를 호출하는 메서드
    func fetchAccountSummary() async throws -> AccountSummary {
        try await rateLimiter.acquireSlot(priority: .backgroundQuery)
        return try await wrappedClient.fetchAccountSummary()
    }
}
