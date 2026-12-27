// [블럭 1/2]
// ============================================================================
// 파일명: PriceDefenseMomentumStrategy.swift
// 설명: 주가 방어율·선택된 분봉 이평 각도·매매심리 필터 및 개별 조건 On/Off 스위치를 반영하는 매매 전략 엔진 모듈
// 변경이력:
// 1. 2026-12-26 16:12, 주가 방어율·선택된 분봉(기본값: 3분봉) 이평 각도·매매심리 과열 차단 및 매도벽·투매 선제 청산 구현
// 2. 2026-12-27 16:25, 각 진입·청산 조건별 On/Off 스위치(useBidAskRatio, useBuyPressure, useDefenseScore, useBidCancellation, useTrailingProfit, useStopLoss) 반영
// ============================================================================

import Foundation

/// 주가 방어력, 선택된 분봉 이평 각도, 매매심리 필터 및 매도벽 선제 청산을 결합한 매매 전략 구현체
struct PriceDefenseMomentumStrategy: TradingStrategyProtocol {
    let strategyName: String = "주가방어력 + 이평각도 + 매매심리"
    
    let useBidAskRatio: Bool
    let minBidAskRatio: Double
    let useBuyPressure: Bool
    let minBuyPressure: Double
    let useDefenseScore: Bool
    let minDefenseScore: Double
    let useBidCancellation: Bool
    let maxBidCancellationRate: Double
    let maAngleRule: MovingAverageAngleRule
    
    let useTrailingProfit: Bool
    let targetProfitRate: Double
    let trailingStopDropRate: Double
    let useStopLoss: Bool
    let stopLossRate: Double
    
    let useSellWallExit: Bool
    let maxSellToBuyWallRatio: Double
    
    let useSentimentOverheatBlock: Bool
    let maxEntrySentimentScore: Int
    let useSentimentPanicExit: Bool
    let minExitSentimentScore: Int
    
    init(
        useBidAskRatio: Bool = true,
        minBidAskRatio: Double = 1.5,
        useBuyPressure: Bool = true,
        minBuyPressure: Double = 0.65,
        useDefenseScore: Bool = true,
        minDefenseScore: Double = 0.70,
        useBidCancellation: Bool = true,
        maxBidCancellationRate: Double = 0.25,
        maAngleRule: MovingAverageAngleRule = MovingAverageAngleRule(
            timeframe: .min3,
            useMA3: false, minAngleMA3: 10.0,
            useMA5: false, minAngleMA5: 10.0,
            useMA20: true, minAngleMA20: 0.0
        ),
        useTrailingProfit: Bool = true,
        targetProfitRate: Double = 0.015,
        trailingStopDropRate: Double = 0.004,
        useStopLoss: Bool = true,
        stopLossRate: Double = -0.008,
        useSellWallExit: Bool = true,
        maxSellToBuyWallRatio: Double = 2.5,
        useSentimentOverheatBlock: Bool = true,
        maxEntrySentimentScore: Int = 88,
        useSentimentPanicExit: Bool = true,
        minExitSentimentScore: Int = 20
    ) {
        self.useBidAskRatio = useBidAskRatio
        self.minBidAskRatio = minBidAskRatio
        self.useBuyPressure = useBuyPressure
        self.minBuyPressure = minBuyPressure
        self.useDefenseScore = useDefenseScore
        self.minDefenseScore = minDefenseScore
        self.useBidCancellation = useBidCancellation
        self.maxBidCancellationRate = maxBidCancellationRate
        self.maAngleRule = maAngleRule
        self.useTrailingProfit = useTrailingProfit
        self.targetProfitRate = targetProfitRate
        self.trailingStopDropRate = trailingStopDropRate
        self.useStopLoss = useStopLoss
        self.stopLossRate = stopLossRate
        self.useSellWallExit = useSellWallExit
        self.maxSellToBuyWallRatio = maxSellToBuyWallRatio
        self.useSentimentOverheatBlock = useSentimentOverheatBlock
        self.maxEntrySentimentScore = maxEntrySentimentScore
        self.useSentimentPanicExit = useSentimentPanicExit
        self.minExitSentimentScore = minExitSentimentScore
    }
    // [블럭 2/2]
        func evaluateEntry(context: SymbolMarketContext) -> TradeSignal {
            guard let latestTick = context.recentTicks.last,
                  latestTick.totalAskVolume > 0,
                  latestTick.currentPrice > 0 else {
                return .hold
            }
            
            let sentiment = context.participantSentiment()
            if useSentimentOverheatBlock && sentiment.score >= maxEntrySentimentScore {
                return .hold
            }
            
            if useBidCancellation {
                let cancelRate = context.pureBidCancellationRate(seconds: 5.0)
                guard cancelRate <= maxBidCancellationRate else { return .hold }
            }
            
            let bidAskRatio = Double(latestTick.totalBidVolume) / Double(latestTick.totalAskVolume)
            if useBidAskRatio {
                guard bidAskRatio >= minBidAskRatio else { return .hold }
            }
            
            let buyPressure = context.recentBuyPressure(seconds: 15)
            if useBuyPressure {
                guard buyPressure >= minBuyPressure else { return .hold }
            }
            
            if useDefenseScore {
                let defenseRatio = context.priceDefenseRatio(seconds: 60)
                guard defenseRatio >= minDefenseScore else { return .hold }
            }
            
            let angles = context.movingAverageAngles(timeframe: maAngleRule.timeframe)
            if maAngleRule.useMA3 && angles.ma3 < maAngleRule.minAngleMA3 { return .hold }
            if maAngleRule.useMA5 && angles.ma5 < maAngleRule.minAngleMA5 { return .hold }
            if maAngleRule.useMA20 && angles.ma20 < maAngleRule.minAngleMA20 { return .hold }
            
            let angleSummary = maAngleRule.describeMatchedConditions(angles: angles)
            let reason = String(
                format: "방어력·심리 매수 (잔량비:%.2f배, 체결강도:%.0f%%, 심리:%d점, %@)",
                bidAskRatio, buyPressure * 100, sentiment.score, angleSummary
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
            
            if useStopLoss && currentProfitRate <= stopLossRate {
                let reason = String(format: "손절 제한선 도달 (수익률: %.2f%%)", currentProfitRate * 100)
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
            
            if useTrailingProfit && peakProfitRate >= targetProfitRate {
                let dropFromPeak = Double(highestPriceSinceEntry - currentPrice) / Double(highestPriceSinceEntry)
                if dropFromPeak >= trailingStopDropRate {
                    let reason = String(
                        format: "트레일링 스탑 익절 실행 (최고 %.2f%% -> 현재 %.2f%%)",
                        peakProfitRate * 100, currentProfitRate * 100
                    )
                    return .sell(symbol: context.symbol, price: latestTick.bestBidPrice, reason: reason)
                }
            }
            
            return .hold
        }
    }
