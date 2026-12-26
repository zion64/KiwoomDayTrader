// ============================================================================
// 파일명: TradeSignal.swift
// 생성일시: 2026-12-25 13:19:00
// 설명: 매매 전략 엔진의 평가 결과(관망, 매수, 매도)와 사유를 표현하는 열거형 모델 모듈
// ============================================================================

import Foundation

/// 전략 엔진의 매매 시그널 평가 결과 열거형
enum TradeSignal: Sendable {
    case hold
    case buy(symbol: String, price: Int, reason: String)
    case sell(symbol: String, price: Int, reason: String)
}
