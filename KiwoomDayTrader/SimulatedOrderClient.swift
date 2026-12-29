// [SimulatedOrderClient.swift - 블럭 1/1]
// ============================================================================
// 파일명: SimulatedOrderClient.swift
// 설명: 시뮬레이션 모드에서 실제 증권사 서버 호출 없이 가상 계좌에 즉시 주문을 체결·정정·취소시키는 주문 실행 구현체 모듈
// 변경이력:
// 1. 2026-12-25 14:52, 가상 계좌 즉시 체결 주문 실행 구현체 초기 구현
// 2. 2026-12-30 01:45, OrderExecutingProtocol 정정주문(modifyOrder) 인터페이스 준수 구현 추가
// ============================================================================

import Foundation

/// 가상 주문 체결 클라이언트 액터
actor SimulatedOrderClient: OrderExecutingProtocol {
    private let environment: SimulatedMarketEnvironment
    
    init(environment: SimulatedMarketEnvironment) {
        self.environment = environment
    }
    
    /// 가상 시장 환경에 주문을 전달하여 즉시 체결 결과를 반환하는 메서드
    func placeOrder(_ request: OrderRequest) async throws -> OrderResult {
        return await environment.executeSimulatedOrder(request)
    }
    
    /// 시뮬레이션 환경에서 미체결 지정가 정정 성공 및 주문번호를 반환하는 메서드
    func modifyOrder(orderNumber: String, symbol: String, quantity: Int, newPrice: Int) async throws -> String? {
        return orderNumber
    }
    
    /// 시뮬레이션 환경에서 미체결 취소 성공을 반환하는 메서드
    func cancelOrder(orderNumber: String, symbol: String, quantity: Int) async throws -> Bool {
        return true
    }
}
