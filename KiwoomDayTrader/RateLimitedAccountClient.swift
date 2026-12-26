// ============================================================================
// 파일명: RateLimitedAccountClient.swift
// 생성일시: 2026-12-25 14:24:00
// 설명: 계좌 평가현황 조회 요청 전 ApiRateLimiter 슬롯을 획득하여 유량 제한(429 오류)을 방지하는 데코레이터 미들웨어 모듈
// ============================================================================

import Foundation

/// 유량 제한 보호기가 적용된 계좌 조회 데코레이터 구조체
struct RateLimitedAccountClient: AccountQueryingProtocol {
    private let wrappedClient: AccountQueryingProtocol
    private let rateLimiter: RateLimitingProtocol
    
    init(wrappedClient: AccountQueryingProtocol, rateLimiter: RateLimitingProtocol) {
        self.wrappedClient = wrappedClient
        self.rateLimiter = rateLimiter
    }
    
    /// 유량 제한 슬롯을 획득한 후 하위 계좌 조회 클라이언트를 호출하는 메서드
    func fetchAccountSummary() async throws -> AccountSummary {
        try await rateLimiter.acquireSlot()
        return try await wrappedClient.fetchAccountSummary()
    }
}
