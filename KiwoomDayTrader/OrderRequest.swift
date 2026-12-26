// ============================================================================
// 파일명: OrderRequest.swift
// 설명: 키움증권 현금 주문 API(kt10000/kt10001) 규격에 맞춘 종목코드, 매매구분, 거래소, 지정가 강제 여부, 수량, 단가 도메인 모델 모듈
// 변경이력:
// 1. 2026-12-25 14:01, 키움증권 현금 주문 API 규격에 맞춘 기본 주문 요청 모델 생성
// 2. 2026-12-27 00:40, 하위 네트워크 클라이언트의 싱글톤 의존 제거를 위해 exchangeOption 및 forceLimitOrder 필드 추가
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
    let exchangeOption: TradingExchangeOption
    let forceLimitOrder: Bool
    
    init(
        symbol: String,
        side: Side,
        orderType: OrderType,
        quantity: Int,
        price: Int,
        exchangeOption: TradingExchangeOption = .krx,
        forceLimitOrder: Bool = false
    ) {
        self.symbol = symbol
        self.side = side
        self.orderType = orderType
        self.quantity = quantity
        self.price = price
        self.exchangeOption = exchangeOption
        self.forceLimitOrder = forceLimitOrder
    }
}
