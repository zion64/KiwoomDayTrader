// ============================================================================
// 파일명: SimulatedAccountClient.swift
// 생성일시: 2026-12-25 14:52:00
// 설명: 시뮬레이션 모드의 가상 예수금과 보유 종목별 평가손익 현황을 반환하는 계좌 조회 구현체 모듈
// ============================================================================

import Foundation

/// 가상 계좌 잔고 및 평가현황 조회 클라이언트 액터
actor SimulatedAccountClient: AccountQueryingProtocol {
    private let environment: SimulatedMarketEnvironment
    
    init(environment: SimulatedMarketEnvironment) {
        self.environment = environment
    }
    
    /// 가상 시장 환경의 현재 예수금 및 보유 종목 평가손익 요약을 반환하는 메서드
    func fetchAccountSummary() async throws -> AccountSummary {
        return await environment.getSimulatedAccountSummary()
    }
}
