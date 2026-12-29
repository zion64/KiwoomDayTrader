// [SymbolLiveMetrics.swift - 블럭 1/1]
// ============================================================================
// 파일명: SymbolLiveMetrics.swift
// 설명: 바스켓 각 종목의 현재가, 당일 공식 시가·고가·저가, VWAP, 이평선 각도, 매매심리, 실시간 10호가 및 최근 체결 스냅샷 모델 모듈
// 변경이력:
// 1. 2026-12-26 01:40, 실시간 전략 지표·매매심리·10호가·최근 체결 모니터링 스냅샷 모델 초기 구현
// 2. 2026-12-29 17:22, 10호가창 '시'·'고'·'저' 배지 정확한 매칭을 위한 당일 공식 시가(intradayOpenPrice)·고가·저가 필드 추가
// ============================================================================

import Foundation

/// 호가창 좌측 하단에 표시되는 개별 실시간 체결 틱 요약 모델 구조체
nonisolated struct RecentTradeTickRecord: Identifiable, Sendable, Equatable {
    let id: UUID
    let price: Int
    let volume: Int
    let isBuyExecution: Bool
    
    /// 개별 체결 틱 요약 레코드를 초기화하는 생성자
    init(id: UUID = UUID(), price: Int, volume: Int, isBuyExecution: Bool) {
        self.id = id
        self.price = price
        self.volume = volume
        self.isBuyExecution = isBuyExecution
    }
}

/// 개별 감시 종목의 실시간 전략 지표, 당일 공식 시가·고가·저가, 매매심리, 10호가 및 최근 체결 모니터링 스냅샷 모델 구조체
nonisolated struct SymbolLiveMetrics: Identifiable, Sendable {
    /// 종목코드를 고유 식별자로 반환하는 계산 프로퍼티
    var id: String { symbol }
    let symbol: String
    let lastUpdated: Date
    let currentPrice: Int
    
    let intradayOpenPrice: Int
    let intradayHighPrice: Int
    let intradayLowPrice: Int
    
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
