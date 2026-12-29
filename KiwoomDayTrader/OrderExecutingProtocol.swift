// [OrderExecutingProtocol.swift - 블럭 1/1]
// ============================================================================
// 파일명: OrderExecutingProtocol.swift
// 설명: 증권사 매수·매도 주문 전송, 정정(kt10002) 및 미체결 취소(kt10003) 기능을 추상화한 인터페이스 프로토콜 모듈
// 변경이력:
// 1. 2026-12-25 13:30, 증권사 매수·매도 주문 전송 및 미체결 취소 기능 인터페이스 초기 정의
// 2. 2026-12-30 01:45, 손절 지정가 1호가 추격 정정을 위한 modifyOrder(kt10002) 메서드 규약 추가
// ============================================================================

import Foundation

/// 주문 실행기 추상화 프로토콜
protocol OrderExecutingProtocol: Sendable {
    /// 신규 매수 또는 매도 주문을 비동기로 전송하는 메서드
    func placeOrder(_ request: OrderRequest) async throws -> OrderResult
    
    /// 특정 주문번호의 미체결 지정가 주문 단가를 정정하는 메서드 (kt10002)
    func modifyOrder(orderNumber: String, symbol: String, quantity: Int, newPrice: Int) async throws -> String?
    
    /// 특정 주문번호의 미체결 주문을 취소하는 메서드 (kt10003)
    func cancelOrder(orderNumber: String, symbol: String, quantity: Int) async throws -> Bool
}
