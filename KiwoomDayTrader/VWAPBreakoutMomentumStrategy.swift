// ============================================================================
// 파일명: VWAPBreakoutMomentumStrategy.swift
// 생성일시: 2026-12-26 16:12:00
// 설명: VWAP 상향 돌파·선택된 분봉(기본값: 3분봉) 이평 각도·매매심리 필터 및 매도벽·패닉 투매 선제 청산 전략 전체 모듈
// ============================================================================

import Foundation

/// 장중 거래량가중평균가격(VWAP) 돌파 모멘텀, 선택된 분봉 이평 각도 및 매매심리 필터 매매 전략 구현체
struct VWAPBreakoutMomentumStrategy: TradingStrategyProtocol {
    let strategyName: String = "VWAP 돌파 + 수급추종 + 매매심리"
    
    let minBuyPressure: Double
    let maxBidCancellationRate: Double
    let maAngleRule: MovingAverageAngleRule
    let minVWAPBreakoutPercent: Double
    let maxVWAPChasePercent: Double
    
    let targetProfitRate: Double
    let trailingStopDropRate: Double
    let stopLossRate: Double
    
    let useSellWallExit: Bool
    let maxSellToBuyWallRatio: Double
    
    let useSentimentOverheatBlock: Bool
    let maxEntrySentimentScore: Int
    let useSentimentPanicExit: Bool
    let minExitSentimentScore: Int
    
    init(
        minBuyPressure: Double = 0.65,
        maxBidCancellationRate: Double = 0.25,
        maAngleRule: MovingAverageAngleRule = MovingAverageAngleRule(
            timeframe: .min3,
            useMA3: false, minAngleMA3: 10.0,
            useMA5: false, minAngleMA5: 10.0,
            useMA20: true, minAngleMA20: 0.0
        ),
        minVWAPBreakoutPercent: Double = 0.05,
        maxVWAPChasePercent: Double = 2.50,
        targetProfitRate: Double = 0.015,
        trailingStopDropRate: Double = 0.004,
        stopLossRate: Double = -0.008,
        useSellWallExit: Bool = true,
        maxSellToBuyWallRatio: Double = 2.5,
        useSentimentOverheatBlock: Bool = true,
        maxEntrySentimentScore: Int = 88,
        useSentimentPanicExit: Bool = true,
        minExitSentimentScore: Int = 20
    ) {
        self.minBuyPressure = minBuyPressure
        self.maxBidCancellationRate = maxBidCancellationRate
        self.maAngleRule = maAngleRule
        self.minVWAPBreakoutPercent = minVWAPBreakoutPercent
        self.maxVWAPChasePercent = maxVWAPChasePercent
        self.targetProfitRate = targetProfitRate
        self.trailingStopDropRate = trailingStopDropRate
        self.stopLossRate = stopLossRate
        self.useSellWallExit = useSellWallExit
        self.maxSellToBuyWallRatio = maxSellToBuyWallRatio
        self.useSentimentOverheatBlock = useSentimentOverheatBlock
        self.maxEntrySentimentScore = maxEntrySentimentScore
        self.useSentimentPanicExit = useSentimentPanicExit
        self.minExitSentimentScore = minExitSentimentScore
    }
    
    func evaluateEntry(context: SymbolMarketContext) -> TradeSignal {
        guard let latestTick = context.recentTicks.last,
              latestTick.currentPrice > 0 else {
            return .hold
        }
        
        let sentiment = context.participantSentiment()
        if useSentimentOverheatBlock && sentiment.score >= maxEntrySentimentScore {
            return .hold
        }
        
        let cancelRate = context.pureBidCancellationRate(seconds: 5.0)
        guard cancelRate <= maxBidCancellationRate else { return .hold }
        
        let vwapDeviation = context.vwapDeviationPercent()
        guard vwapDeviation >= minVWAPBreakoutPercent && vwapDeviation <= maxVWAPChasePercent else {
            return .hold
        }
        
        let buyPressure = context.recentBuyPressure(seconds: 15)
        guard buyPressure >= minBuyPressure else { return .hold }
        
        let angles = context.movingAverageAngles(timeframe: maAngleRule.timeframe)
        if maAngleRule.useMA3 && angles.ma3 < maAngleRule.minAngleMA3 { return .hold }
        if maAngleRule.useMA5 && angles.ma5 < maAngleRule.minAngleMA5 { return .hold }
        if maAngleRule.useMA20 && angles.ma20 < maAngleRule.minAngleMA20 { return .hold }
        
        let angleSummary = maAngleRule.describeMatchedConditions(angles: angles)
        let reason = String(
            format: "VWAP 상향돌파 (이격:+%.2f%%, 체결강도:%.0f%%, 심리:%d점, %@)",
            vwapDeviation, buyPressure * 100, sentiment.score, angleSummary
        )
        return .buy(symbol: context.symbol, price: latestTick.bestAskPrice, reason: reason)
    }
    
    func evaluateExit(
        context: SymbolMarketContext,
        entryPrice: Int,
        highestPriceSinceEntry: Int,
        currentQty: Int
    ) -> TradeSignal {
        guard currentQty > 0,
              let latestTick = context.recentTicks.last,
              entryPrice > 0 else {
            return .hold
        }
        
        let currentPrice = latestTick.currentPrice
        let currentProfitRate = Double(currentPrice - entryPrice) / Double(entryPrice)
        let peakProfitRate = Double(highestPriceSinceEntry - entryPrice) / Double(entryPrice)
        let vwapDeviation = context.vwapDeviationPercent()
        
        if currentProfitRate <= stopLossRate {
            let reason = String(format: "VWAP 전략 손절 도달 (수익률: %.2f%%)", currentProfitRate * 100)
            return .sell(symbol: context.symbol, price: latestTick.bestBidPrice, reason: reason)
        }
        
        if useSentimentPanicExit {
            let sentiment = context.participantSentiment()
            if sentiment.score <= minExitSentimentScore {
                let reason = String(
                    format: "매매심리 패닉 투매 선제 청산 (심리지수 %d점 ≤ %d점)",
                    sentiment.score, minExitSentimentScore
                )
                return .sell(symbol: context.symbol, price: latestTick.bestBidPrice, reason: reason)
            }
        }
        
        if useSellWallExit {
            let wallRatio = context.sellToBuyWallRatio()
            if wallRatio >= maxSellToBuyWallRatio {
                let reason = String(
                    format: "매도벽 급증 선제 청산 (매도/매수 잔량 %.1f배 ≥ %.1f배)",
                    wallRatio, maxSellToBuyWallRatio
                )
                return .sell(symbol: context.symbol, price: latestTick.bestBidPrice, reason: reason)
            }
        }
        
        if vwapDeviation <= -0.15 {
            let reason = String(
                format: "VWAP 지지선 이탈 청산 (VWAP 대비 %.2f%%, 수익률 %.2f%%)",
                vwapDeviation, currentProfitRate * 100
            )
            return .sell(symbol: context.symbol, price: latestTick.bestBidPrice, reason: reason)
        }
        
        if peakProfitRate >= targetProfitRate {
            let dropFromPeak = Double(highestPriceSinceEntry - currentPrice) / Double(highestPriceSinceEntry)
            if dropFromPeak >= trailingStopDropRate {
                let reason = String(
                    format: "VWAP 트레일링 익절 (최고 %.2f%% -> 현재 %.2f%%)",
                    peakProfitRate * 100, currentProfitRate * 100
                )
                return .sell(symbol: context.symbol, price: latestTick.bestBidPrice, reason: reason)
            }
        }
        
        return .hold
    }
}
