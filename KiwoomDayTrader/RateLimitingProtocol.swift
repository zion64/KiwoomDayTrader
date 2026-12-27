// ============================================================================
// 파일명: RateLimitingProtocol.swift
// 설명: 외부 증권사 API의 초당 호출 한도(Rate Limit) 및 요청 우선순위(매도 청산 최우선) 슬롯 규약 정의 모듈
// 변경이력:
// 1. 2026-12-25 14:20, 비동기 슬롯 획득 프로토콜 초기 정의
// 2. 2026-12-27 09:25, 손절·익절 매도 최우선 통과를 위한 ApiRequestPriority 열거형 및 acquireSlot(priority:) 추가
// ============================================================================

import Foundation

/// API 호출 긴급도 및 실행 우선순위 열거형 (낮은 rawValue일수록 먼저 실행)
nonisolated enum ApiRequestPriority: Int, Comparable, Sendable {
    /// 손절·익절·일괄 청산 매도 및 주문 취소 (최우선 통과)
    case criticalSell = 0
    /// 신규 매수 진입 주문
    case normalBuy = 1
    /// 계좌 잔고, 종목 마스터, 과거 분봉 차트 등 조회 요청
    case backgroundQuery = 2
    
    static func < (lhs: ApiRequestPriority, rhs: ApiRequestPriority) -> Bool {
        return lhs.rawValue < rhs.rawValue
    }
}

/// API 호출 유량 제한 제어 추상화 프로토콜
protocol RateLimitingProtocol: Sendable {
    /// 지정된 우선순위에 따라 다음 API 요청 실행 슬롯을 획득하는 메서드
    func acquireSlot(priority: ApiRequestPriority) async throws
}

extension RateLimitingProtocol {
    /// 우선순위를 명시하지 않은 일반 조회 호출은 후순위(.backgroundQuery)로 슬롯을 획득하는 기본 구현
    func acquireSlot() async throws {
        try await acquireSlot(priority: .backgroundQuery)
    }
}
