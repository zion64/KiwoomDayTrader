// ============================================================================
// 파일명: DailyRiskGuard.swift
// 생성일시: 2026-12-25 16:24:00
// 설명: 당일 누적 실현손익이 설정된 일일 최대 손실 허용 한도를 초과했는지 판별하고 잔여 손실 여유분을 산출하는 리스크 가드 모델 모듈
// ============================================================================

import Foundation

/// 일일 최대 손실 한도(Daily Loss Limit) 초과 여부 판별 모델
nonisolated struct DailyRiskGuard: Sendable {
    /// 일일 최대 허용 손실 금액 (양수 기준 저장, 예: 300,000 -> 누적 손실 -300,000원 도달 시 차단)
    var maxDailyLossAmount: Int
    
    init(maxDailyLossAmount: Int = 300_000) {
        self.maxDailyLossAmount = max(10_000, abs(maxDailyLossAmount))
    }
    
    /// 당일 누적 실현손익(음수일 경우 손실)이 최대 허용 손실 한도에 도달하거나 초과했는지 여부를 반환하는 메서드
    func isLossLimitBreached(cumulativeRealizedPnL: Int) -> Bool {
        return cumulativeRealizedPnL <= -maxDailyLossAmount
    }
    
    /// 일일 손실 한도 도달까지 남은 손실 여유 금액(원)을 반환하는 메서드
    func remainingLossAllowance(cumulativeRealizedPnL: Int) -> Int {
        return max(0, maxDailyLossAmount + cumulativeRealizedPnL)
    }
}

