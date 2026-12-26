// ============================================================================
// 파일명: HoldingPosition.swift
// 생성일시: 2026-12-25 14:24:00
// 설명: 보유 중인 개별 종목의 수량, 매입평균단가, 현재가, 평가손익 및 수익률(%)을 표현하는 도메인 모델 모듈
// ============================================================================

import Foundation

/// 계좌 내 개별 보유 종목 포지션 및 실시간 평가손익 도메인 모델
struct HoldingPosition: Identifiable, Sendable, Equatable {
    var id: String { symbol }
    
    let symbol: String
    let symbolName: String
    let quantity: Int
    let averageBuyPrice: Int
    var currentPrice: Int
    
    var totalPurchaseAmount: Int {
        return averageBuyPrice * quantity
    }
    
    var totalEvaluationAmount: Int {
        return currentPrice * quantity
    }
    
    var profitLossAmount: Int {
        return totalEvaluationAmount - totalPurchaseAmount
    }
    
    var profitLossRate: Double {
        guard totalPurchaseAmount > 0 else { return 0.0 }
        return (Double(profitLossAmount) / Double(totalPurchaseAmount)) * 100.0
    }
}
