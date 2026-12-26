// ============================================================================
// 파일명: TradeCostCalculator.swift
// 설명: 왕복 거래비용률(수수료·세금)을 공제한 세후 순수익률과 목표 매도가를 산출하는 순수 도메인 계산기 모듈
// 변경이력:
// 1. 2026-12-25 20:02, 왕복 거래비용률 공제 세후 순수익률 및 목표 매도가 계산기 구현
// 2. 2026-12-27 00:40, 도메인 계층의 전역 저장소(SystemSettingsStore) 직접 의존 제거 및 순수 함수·명시적 주입 구조로 리팩토링
// ============================================================================

import Foundation

/// 국내주식 거래비용(수수료·세금) 공제 후 순수익률 계산 순수 도메인 유틸리티 열거형
nonisolated enum TradeCostCalculator {
    /// 기본 왕복 거래비용률 (0.20% = 0.0020)
    static let defaultRoundTripCostRate: Double = 0.0020
    
    /// 매입단가와 현재가를 기준으로 왕복 수수료 및 제세금을 공제한 세후 순수익률을 반환하는 정적 메서드
    static func netProfitRate(
        entryPrice: Int,
        currentPrice: Int,
        costRate: Double = defaultRoundTripCostRate
    ) -> Double {
        guard entryPrice > 0, currentPrice > 0 else { return 0.0 }
        let appliedRate = max(0.0, costRate)
        let grossBuy = Double(entryPrice)
        let grossSell = Double(currentPrice)
        let sellCost = grossSell * appliedRate
        let netProfit = (grossSell - grossBuy) - sellCost
        return netProfit / grossBuy
    }
    
    /// 목표 세후 순수익률을 달성하기 위해 도달해야 하는 최소 매도 호가를 계산하는 정적 메서드
    static func requiredTargetPrice(
        entryPrice: Int,
        targetNetRate: Double,
        costRate: Double = defaultRoundTripCostRate
    ) -> Int {
        guard entryPrice > 0 else { return 0 }
        let appliedRate = max(0.0, costRate)
        let divisor = max(0.01, 1.0 - appliedRate)
        let rawTarget = (Double(entryPrice) * (1.0 + targetNetRate)) / divisor
        return Int(ceil(rawTarget))
    }
}
