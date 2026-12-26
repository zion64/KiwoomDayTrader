// ============================================================================
// 파일명: MarketTickSnapshot.swift
// 생성일시: 2026-12-26 01:38:00
// 설명: 실시간 체결 틱 및 매도·매수 10호가 잔량(10-Level Order Book) 스냅샷을 담는 불변 값 타입 모델 모듈
// ============================================================================

import Foundation

/// 개별 호가 단계(가격 및 잔량) 모델
nonisolated struct OrderBookLevel: Identifiable, Sendable, Equatable {
    var id: Int { price }
    let price: Int
    let volume: Int
}

/// 실시간 체결 및 10단계 호가 잔량 통합 스냅샷 모델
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
    
    /// 표준 10호가 포함 생성자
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
        bidLevels: [OrderBookLevel] = []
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
