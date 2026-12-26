// ============================================================================
// 파일명: SymbolLiveMetrics.swift
// 생성일시: 2026-12-26 01:40:00
// 설명: 바스켓 각 종목의 현재가, VWAP, 이평선 각도, 매매심리, 실시간 10호가 및 좌측 하단 최근 체결 내역 스냅샷 모델
// ============================================================================

import Foundation

/// 호가창 좌측 하단에 표시되는 개별 실시간 체결 틱 요약 모델
nonisolated struct RecentTradeTickRecord: Identifiable, Sendable, Equatable {
    let id: UUID
    let price: Int
    let volume: Int
    let isBuyExecution: Bool
    
    init(id: UUID = UUID(), price: Int, volume: Int, isBuyExecution: Bool) {
        self.id = id
        self.price = price
        self.volume = volume
        self.isBuyExecution = isBuyExecution
    }
}

/// 개별 감시 종목의 실시간 전략 지표, 매매심리, 10호가 및 최근 체결 모니터링 스냅샷 모델
nonisolated struct SymbolLiveMetrics: Identifiable, Sendable {
    var id: String { symbol }
    let symbol: String
    let lastUpdated: Date
    let currentPrice: Int
    
    let vwapPrice: Int
    let vwapDeviationPercent: Double
    
    let angleMA3: Double
    let angleMA5: Double
    let angleMA20: Double
    
    let bidAskRatio: Double
    let buyPressure: Double
    let defenseRatio: Double
    let cancellationRate: Double
    
    let sentimentScore: Int
    let sentimentRegime: MarketSentimentRegime
    
    let totalAskVolume: Int
    let totalBidVolume: Int
    let askLevels: [OrderBookLevel]
    let bidLevels: [OrderBookLevel]
    let recentTrades: [RecentTradeTickRecord]
}
