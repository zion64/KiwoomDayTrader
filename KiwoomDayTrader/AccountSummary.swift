// ============================================================================
// 파일명: AccountSummary.swift
// 생성일시: 2026-12-25 14:24:00
// 설명: 계좌 예수금, 총 매입금액, 총 평가금액, 총 평가손익 및 보유 종목 리스트를 캡슐화하는 도메인 모델 모듈
// ============================================================================

import Foundation

/// 계좌 전체 평가현황 요약 및 보유 종목 목록 도메인 모델
struct AccountSummary: Sendable, Equatable {
    let depositAmount: Int
    let totalPurchaseAmount: Int
    let totalEvaluationAmount: Int
    let totalProfitLossAmount: Int
    let totalProfitLossRate: Double
    var holdings: [HoldingPosition]
    
    static let empty = AccountSummary(
        depositAmount: 0,
        totalPurchaseAmount: 0,
        totalEvaluationAmount: 0,
        totalProfitLossAmount: 0,
        totalProfitLossRate: 0.0,
        holdings: []
    )
    
    /// 실시간 틱 가격 변동을 반영하여 개별 종목과 계좌 전체 평가손익을 즉시 재계산하는 메서드
    mutating func updateLivePrice(symbol: String, newPrice: Int) {
        guard newPrice > 0,
              let index = holdings.firstIndex(where: { $0.symbol == symbol }) else { return }
        
        holdings[index].currentPrice = newPrice
    }
    
    /// 보유 종목들의 최신 평가금액을 합산하여 계좌 전체 평가손익 및 수익률을 반환하는 계산 프로퍼티
    var liveTotalEvaluationAmount: Int {
        return holdings.reduce(0) { $0 + $1.totalEvaluationAmount }
    }
    
    var liveTotalProfitLossAmount: Int {
        return holdings.reduce(0) { $0 + $1.profitLossAmount }
    }
    
    var liveTotalProfitLossRate: Double {
        let purchase = holdings.reduce(0) { $0 + $1.totalPurchaseAmount }
        guard purchase > 0 else { return totalProfitLossRate }
        return (Double(liveTotalProfitLossAmount) / Double(purchase)) * 100.0
    }
}
