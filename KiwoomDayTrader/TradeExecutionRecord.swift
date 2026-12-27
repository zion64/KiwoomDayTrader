// [블럭 1/1]
// ============================================================================
// 파일명: TradeExecutionRecord.swift
// 설명: 개별 매수·매도 체결 내역, 실현손익, 수익률 및 캔들 차트 마커 매칭용 시세 타임스탬프(chartCandleTimestamp) 도메인 모델 모듈
// 변경이력:
// 1. 2026-12-25 15:46, 개별 매수·매도 체결 및 실현손익 기록 모델 초기 구현
// 2. 2026-12-27 20:16, 시뮬레이션·실전 모두 정확한 캔들 봉 위에 체결 마커를 표시하기 위해 chartCandleTimestamp 필드 추가
// ============================================================================

import Foundation

/// 매수·매도 개별 체결 및 실현손익 기록 모델
nonisolated struct TradeExecutionRecord: Identifiable, Sendable {
    let id: UUID
    let timestamp: Date
    let chartCandleTimestamp: Date?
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
        chartCandleTimestamp: Date? = nil,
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
        self.chartCandleTimestamp = chartCandleTimestamp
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
