// ============================================================================
// 파일명: TradeExecutionRecord.swift
// 생성일시: 2026-12-25 15:46:00
// 설명: 개별 매수·매도 체결 내역과 매도 시점의 실현손익, 수익률 및 진입·청산 사유를 캡슐화하는 도메인 모델 모듈
// ============================================================================

import Foundation

/// 매수·매도 개별 체결 및 실현손익 기록 모델
nonisolated struct TradeExecutionRecord: Identifiable, Sendable {
    let id: UUID
    let timestamp: Date
    let symbol: String
    let stockName: String
    let side: OrderRequest.Side
    let quantity: Int
    let price: Int
    let entryAveragePrice: Int?
    let realizedPnL: Int?
    let realizedReturnRate: Double?
    let reason: String
    
    init(
        timestamp: Date = Date(),
        symbol: String,
        stockName: String,
        side: OrderRequest.Side,
        quantity: Int,
        price: Int,
        entryAveragePrice: Int? = nil,
        realizedPnL: Int? = nil,
        realizedReturnRate: Double? = nil,
        reason: String
    ) {
        self.id = UUID()
        self.timestamp = timestamp
        self.symbol = symbol
        self.stockName = stockName
        self.side = side
        self.quantity = quantity
        self.price = price
        self.entryAveragePrice = entryAveragePrice
        self.realizedPnL = realizedPnL
        self.realizedReturnRate = realizedReturnRate
        self.reason = reason
    }
}
