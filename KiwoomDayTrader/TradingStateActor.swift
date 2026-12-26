// ============================================================================
// 파일명: TradingStateActor.swift
// 생성일시: 2026-12-25 14:24:00
// 설명: 종목별 보유 수량, 중복 주문 방지 잠금(Lock), 긴급 정지 상태를 스레드 안전하게 관리하고 외부 잔고와 동기화하는 액터 모듈
// ============================================================================

import Foundation

/// 매매 포지션 및 주문 동시성 잠금 상태를 관리하는 액터
actor TradingStateActor {
    private var holdingQuantities: [String: Int] = [:]
    private var pendingOrderSymbols: Set<String> = []
    private var isKillSwitchActive: Bool = false
    
    /// 긴급 정지 상태 및 진행 중인 주문 여부를 확인하여 신규 주문 가능 여부를 반환하는 메서드
    func canExecuteOrder(for symbol: String) -> Bool {
        guard !isKillSwitchActive else { return false }
        return !pendingOrderSymbols.contains(symbol)
    }
    
    /// 특정 종목에 대해 중복 주문 방지 잠금을 설정하는 메서드
    func lockSymbol(_ symbol: String) {
        pendingOrderSymbols.insert(symbol)
    }
    
    /// 주문 처리 완료 후 잠금을 해제하고 보유 수량을 갱신하는 메서드
    func unlockSymbol(_ symbol: String, updatedQuantity: Int? = nil) {
        pendingOrderSymbols.remove(symbol)
        if let qty = updatedQuantity {
            holdingQuantities[symbol] = qty
        }
    }
    
    /// 실제 계좌 조회 결과(HoldingPosition 목록)를 기준으로 내부 보유 수량 상태를 일괄 동기화하는 메서드
    func syncHoldings(from positions: [HoldingPosition]) {
        var synced: [String: Int] = [:]
        for pos in positions where pos.quantity > 0 {
            synced[pos.symbol] = pos.quantity
        }
        self.holdingQuantities = synced
    }
    
    /// 현재 보유 수량이 1주 이상인 모든 종목 코드와 수량을 반환하는 메서드
    func getAllHoldings() -> [String: Int] {
        return holdingQuantities.filter { $0.value > 0 }
    }
    
    /// 긴급 정지(Kill Switch) 활성화 상태를 변경하는 메서드
    func setKillSwitch(_ active: Bool) {
        isKillSwitchActive = active
    }
}
