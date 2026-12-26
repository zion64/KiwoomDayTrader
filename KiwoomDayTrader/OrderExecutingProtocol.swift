// ============================================================================
// 파일명: OrderExecutingProtocol.swift
// 생성일시: 2026-12-25 13:30:00
// 설명: 증권사 매수·매도 주문 전송 및 미체결 취소 기능을 추상화한 인터페이스 프로토콜 모듈
// ============================================================================

import Foundation

/// 주문 실행기 추상화 프로토콜
protocol OrderExecutingProtocol: Sendable {
    /// 신규 매수 또는 매도 주문을 비동기로 전송하는 메서드
    func placeOrder(_ request: OrderRequest) async throws -> OrderResult
    
    /// 특정 주문번호의 미체결 주문을 취소하는 메서드
    func cancelOrder(orderNumber: String, symbol: String, quantity: Int) async throws -> Bool
}

