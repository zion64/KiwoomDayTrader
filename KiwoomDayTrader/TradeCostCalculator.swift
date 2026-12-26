// ============================================================================
// 파일명: TradeCostCalculator.swift
// 생성일시: 2026-12-25 20:02:00
// 설명: SystemSettingsStore에 설정된 동적 왕복 거래비용률(수수료·세금)을 공제한 세후 순수익률과 목표 매도가를 산출하는 계산기 모듈
// ============================================================================

import Foundation

/// 국내주식 거래비용(수수료·세금) 공제 후 순수익률 계산 유틸리티 열거형
nonisolated enum TradeCostCalculator {
    /// 시스템 환경설정에 지정된 왕복 거래비용률(소수점 비율, 예: 0.20% -> 0.0020)을 동적으로 반환하는 프로퍼티
    static var defaultRoundTripCostRate: Double {
        return max(0.0, SystemSettingsStore.current.roundTripCostPercent / 100.0)
    }
    
    /// 매입단가와 현재가를 기준으로 왕복 수수료 및 제세금을 공제한 세후 순수익률을 반환하는 정적 메서드
    static func netProfitRate(
        entryPrice: Int,
        currentPrice: Int,
        costRate: Double? = nil
    ) -> Double {
        guard entryPrice > 0, currentPrice > 0 else { return 0.0 }
        let appliedRate = costRate ?? defaultRoundTripCostRate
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
        costRate: Double? = nil
    ) -> Int {
        guard entryPrice > 0 else { return 0 }
        let appliedRate = costRate ?? defaultRoundTripCostRate
        let divisor = max(0.01, 1.0 - appliedRate)
        let rawTarget = (Double(entryPrice) * (1.0 + targetNetRate)) / divisor
        return Int(ceil(rawTarget))
    }
}
