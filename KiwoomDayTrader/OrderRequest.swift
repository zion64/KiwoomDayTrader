// ============================================================================
// 파일명: OrderRequest.swift
// 생성일시: 2026-12-25 14:01:00
// 설명: 키움증권 현금 주문 API(kt10000/kt10001) 규격에 맞춘 종목코드, 매매구분(trde_tp), 수량, 단가 도메인 모델 모듈
// ============================================================================

import Foundation

/// 주식 매매 주문 요청 도메인 모델
struct OrderRequest: Sendable {
    enum Side: String, Sendable {
        case buy = "BUY"
        case sell = "SELL"
    }
    
    enum OrderType: String, Sendable {
        case limit = "0"
        case market = "3"
    }
    
    let symbol: String
    let side: Side
    let orderType: OrderType
    let quantity: Int
    let price: Int
}
