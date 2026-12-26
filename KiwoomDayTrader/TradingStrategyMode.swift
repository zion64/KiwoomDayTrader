// ============================================================================
// 파일명: TradingStrategyMode.swift
// 생성일시: 2026-12-25 22:02:00
// 설명: 실행 가능한 매매 전략 플러그인 종류(주가방어력·이평각도 전략 vs VWAP 거래량가중평균가격 돌파 전략)를 정의하는 열거형 모듈
// ============================================================================

import Foundation

/// 대시보드에서 선택 전환 가능한 매매 전략 알고리즘 모드 열거형
nonisolated enum TradingStrategyMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case priceDefense = "주가방어력 + 이평각도"
    case vwapBreakout = "VWAP 돌파 + 수급추종"
    
    var id: String { rawValue }
    
    /// 전략별 핵심 로직 요약 설명을 반환하는 계산 프로퍼티
    var summaryDescription: String {
        switch self {
        case .priceDefense:
            return "호가잔량비·체결강도·가격방어율·허수호가 필터와 선택된 이평선(MA3/5/20) 각도를 결합한 정통 방어형 전략"
        case .vwapBreakout:
            return "장중 거래량가중평균가격(VWAP) 상향 돌파 구간에서 이평선 각도·체결강도를 확인해 진입하고 VWAP 이탈 시 청산하는 추세 돌파 전략"
        }
    }
}
