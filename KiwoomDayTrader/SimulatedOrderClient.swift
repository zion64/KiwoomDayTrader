// ============================================================================
// 파일명: SimulatedOrderClient.swift
// 생성일시: 2026-12-25 14:52:00
// 설명: 시뮬레이션 모드에서 실제 증권사 서버 호출 없이 가상 계좌에 즉시 주문을 체결시키는 주문 실행 구현체 모듈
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
    
    /// 시뮬레이션 환경에서 미체결 취소 성공을 반환하는 메서드
    func cancelOrder(orderNumber: String, symbol: String, quantity: Int) async throws -> Bool {
        return true
    }
}
