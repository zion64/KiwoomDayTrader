// ============================================================================
// 파일명: CashOrderGuard.swift
// 생성일시: 2026-12-25 16:53:00
// 설명: 미수 매매 차단 설정 시 현재 주문가능 예수금(매수 수수료 여유분 포함)을 초과하는 매수 주문을 차단하거나 수량을 제한하는 모델 모듈
// ============================================================================

import Foundation

/// 계좌 주문가능 예수금 기반 미수 방지 주문 수량 산출 모델
nonisolated struct CashOrderGuard: Sendable {
    /// true일 경우 주문가능 예수금을 초과하는 미수 주문을 앱 차원에서 사전 차단
    var preventMarginTrading: Bool
    
    /// 매수 체결 시 위탁수수료 및 슬리피지 여유 마진 비율 (0.05%)
    private let safetyMarginRate: Double = 0.0005
    
    init(preventMarginTrading: Bool = true) {
        self.preventMarginTrading = preventMarginTrading
    }
    
    /// 종목당 최대 예산과 현재 계좌 주문가능 예수금을 비교하여 실행 가능한 안전 매수 수량을 반환하는 메서드
    func calculateSafeBuyQuantity(
        orderPrice: Int,
        maxBudgetPerSymbol: Int,
        availableDeposit: Int
    ) -> (quantity: Int, rejectionReason: String?) {
        guard orderPrice > 0 else {
            return (0, "유효하지 않은 주문 단가(0원)")
        }
        
        let budgetLimitQty = maxBudgetPerSymbol / orderPrice
        guard budgetLimitQty > 0 else {
            return (0, "종목당 투입 예산(\(maxBudgetPerSymbol)원)이 1주 가격(\(orderPrice)원)보다 적음")
        }
        
        guard preventMarginTrading else {
            return (budgetLimitQty, nil)
        }
        
        let unitCostWithMargin = Int(ceil(Double(orderPrice) * (1.0 + safetyMarginRate)))
        let maxAffordableQty = availableDeposit / max(1, unitCostWithMargin)
        
        if maxAffordableQty <= 0 {
            return (0, "미수 차단 작동: 주문가능 예수금(\(availableDeposit)원) 부족으로 매수 차단")
        }
        
        let finalQty = min(budgetLimitQty, maxAffordableQty)
        return (finalQty, nil)
    }
}
