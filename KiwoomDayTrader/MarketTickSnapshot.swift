// [MarketTickSnapshot.swift - 블럭 1/1]
// ============================================================================
// 파일명: MarketTickSnapshot.swift
// 설명: 실시간 체결 틱, 당일 공식 시가·고가·저가(FID 16·17·18) 및 매도·매수 10호가 잔량 스냅샷 모델 모듈
// 변경이력:
// 1. 2026-12-26 01:38, 실시간 체결 틱 및 매도·매수 10호가 잔량 통합 스냅샷 모델 초기 구현
// 2. 2026-12-29 17:22, 키움 실시간 체결(0B) FID 16(시가)·17(고가)·18(저가) 기반 당일 공식 OHLC 필드 추가
// 3. 2027-01-02, 실시간 매도·매수 호가별 갱신 시각을 추가해 주문 전 호가 신선도 검증 지원
// ============================================================================

import Foundation

/// 개별 호가 단계(가격 및 잔량) 모델 구조체
nonisolated struct OrderBookLevel: Identifiable, Sendable, Equatable {
    /// 호가 가격을 고유 식별자로 반환하는 계산 프로퍼티
    var id: Int { price }
    let price: Int
    let volume: Int
}

/// 실시간 체결, 당일 공식 시가·고가·저가 및 10단계 호가 잔량 통합 스냅샷 모델 구조체
nonisolated struct MarketTickSnapshot: Sendable {
    let symbol: String
    let timestamp: Date
    let currentPrice: Int
    let volume: Int
    let isBuyExecution: Bool
    let bestAskPrice: Int
    let bestBidPrice: Int
    let totalAskVolume: Int
    let totalBidVolume: Int
    let askLevels: [OrderBookLevel]
    let bidLevels: [OrderBookLevel]
    let askLevelsUpdatedAt: Date?
    let bidLevelsUpdatedAt: Date?
    let intradayOpenPrice: Int
    let intradayHighPrice: Int
    let intradayLowPrice: Int
    
    /// 표준 10호가 및 당일 공식 시가·고가·저가 포함 생성자
    init(
        symbol: String,
        timestamp: Date = Date(),
        currentPrice: Int,
        volume: Int,
        isBuyExecution: Bool,
        bestAskPrice: Int,
        bestBidPrice: Int,
        totalAskVolume: Int,
        totalBidVolume: Int,
        askLevels: [OrderBookLevel] = [],
        bidLevels: [OrderBookLevel] = [],
        askLevelsUpdatedAt: Date? = nil,
        bidLevelsUpdatedAt: Date? = nil,
        intradayOpenPrice: Int = 0,
        intradayHighPrice: Int = 0,
        intradayLowPrice: Int = 0
    ) {
        self.symbol = symbol
        self.timestamp = timestamp
        self.currentPrice = currentPrice
        self.volume = volume
        self.isBuyExecution = isBuyExecution
        self.bestAskPrice = bestAskPrice
        self.bestBidPrice = bestBidPrice
        self.totalAskVolume = totalAskVolume
        self.totalBidVolume = totalBidVolume
        self.askLevelsUpdatedAt = askLevelsUpdatedAt
        self.bidLevelsUpdatedAt = bidLevelsUpdatedAt
        self.intradayOpenPrice = intradayOpenPrice
        self.intradayHighPrice = intradayHighPrice
        self.intradayLowPrice = intradayLowPrice
        
        if askLevels.isEmpty && bestAskPrice > 0 {
            self.askLevels = Self.buildSynthetic10AskLevels(
                bestAskPrice: bestAskPrice,
                totalAskVolume: totalAskVolume
            )
        } else {
            self.askLevels = askLevels
        }
        
        if bidLevels.isEmpty && bestBidPrice > 0 {
            self.bidLevels = Self.buildSynthetic10BidLevels(
                bestBidPrice: bestBidPrice,
                totalBidVolume: totalBidVolume
            )
        } else {
            self.bidLevels = bidLevels
        }
    }
    
    /// SimulatedMarketEnvironment 등 기존 호출부(totalBidVolume 우선 순서)와 100% 호환되는 편의 생성자
    init(
        symbol: String,
        timestamp: Date = Date(),
        currentPrice: Int,
        volume: Int,
        isBuyExecution: Bool,
        totalBidVolume: Int,
        totalAskVolume: Int,
        bestBidPrice: Int,
        bestAskPrice: Int
    ) {
        self.init(
            symbol: symbol,
            timestamp: timestamp,
            currentPrice: currentPrice,
            volume: volume,
            isBuyExecution: isBuyExecution,
            bestAskPrice: bestAskPrice,
            bestBidPrice: bestBidPrice,
            totalAskVolume: totalAskVolume,
            totalBidVolume: totalBidVolume,
            askLevels: [],
            bidLevels: []
        )
    }
    
    /// KRX 호가 가격대별 호가 단위를 산출하는 정적 헬퍼 메서드
    static func estimateTickStep(price: Int) -> Int {
        switch price {
        case ..<2_000: return 1
        case 2_000..<5_000: return 5
        case 5_000..<20_000: return 10
        case 20_000..<50_000: return 50
        case 50_000..<200_000: return 100
        case 200_000..<500_000: return 500
        default: return 1_000
        }
    }
    
    /// 최우선 매도호가(1호가)로부터 위쪽 10단계(매도 10호가 -> 매도 1호가 순) 호가 배열을 조립하는 메서드
    private static func buildSynthetic10AskLevels(bestAskPrice: Int, totalAskVolume: Int) -> [OrderBookLevel] {
        let weights: [Double] = [0.06, 0.08, 0.11, 0.14, 0.16, 0.12, 0.10, 0.09, 0.08, 0.06]
        let safeTotal = max(100, totalAskVolume)
        var levelsFrom1To10: [OrderBookLevel] = []
        var cursorPrice = bestAskPrice
        
        for idx in 0..<10 {
            let vol = max(1, Int(Double(safeTotal) * weights[idx]))
            levelsFrom1To10.append(OrderBookLevel(price: cursorPrice, volume: vol))
            cursorPrice += estimateTickStep(price: cursorPrice)
        }
        return levelsFrom1To10.reversed()
    }
    
    /// 최우선 매수호가(1호가)로부터 아래쪽 10단계(매수 1호가 -> 매수 10호가 순) 호가 배열을 조립하는 메서드
    private static func buildSynthetic10BidLevels(bestBidPrice: Int, totalBidVolume: Int) -> [OrderBookLevel] {
        let weights: [Double] = [0.07, 0.09, 0.12, 0.15, 0.15, 0.11, 0.09, 0.08, 0.08, 0.06]
        let safeTotal = max(100, totalBidVolume)
        var levelsFrom1To10: [OrderBookLevel] = []
        var cursorPrice = bestBidPrice
        
        for idx in 0..<10 {
            let vol = max(1, Int(Double(safeTotal) * weights[idx]))
            levelsFrom1To10.append(OrderBookLevel(price: cursorPrice, volume: vol))
            let downRef = max(1, cursorPrice - 1)
            cursorPrice = max(1, cursorPrice - estimateTickStep(price: downRef))
        }
        return levelsFrom1To10
    }
}
