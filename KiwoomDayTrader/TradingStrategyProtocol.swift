// ============================================================================
// 파일명: TradingStrategyProtocol.swift
// 생성일시: 2026-12-25 16:12:00
// 설명: 동적 교체가 가능한 매매 알고리즘(진입 평가 및 진입 후 최고가 기반 트레일링 스탑 청산 평가)의 표준 규약을 정의하는 프로토콜 모듈
// ============================================================================

import Foundation

/// 매매 전략 알고리즘 표준 인터페이스 프로토콜
nonisolated protocol TradingStrategyProtocol: Sendable {
    var strategyName: String { get }
    
    /// 신규 매수 진입 조건을 평가하는 메서드
    func evaluateEntry(context: SymbolMarketContext) -> TradeSignal
    
    /// 보유 종목의 매도 청산 조건(트레일링 스탑 포함)을 평가하는 메서드
    func evaluateExit(
        context: SymbolMarketContext,
        entryPrice: Int,
        highestPriceSinceEntry: Int,
        currentQty: Int
    ) -> TradeSignal
}
