// ============================================================================
// 파일명: SymbolMarketContext.swift
// 생성일시: 2026-12-26 11:34:00
// 설명: 실시간 틱·과거 1분봉 통합, 선택된 분봉(1·3·5분봉) 기준 이평 각도(°), VWAP, 매도벽 급증 및 매매심리 산출 컨텍스트 모듈
// ============================================================================

import Foundation

/// 개별 종목의 실시간 시세 및 분봉 컨텍스트 구조체
nonisolated struct SymbolMarketContext: Sendable {
    let symbol: String
    private(set) var recentTicks: [MarketTickSnapshot] = []
    private(set) var oneMinuteBars: [IntradayCandleBar] = []
    private var cumulativePriceVolume: Double = 0.0
    private var cumulativeVolume: Int = 0
    private var intradayHigh: Int = 0
    private var intradayLow: Int = Int.max
    
    private let maxTickWindow: Int = 400
    private let maxOneMinuteBars: Int = 300
    
    init(symbol: String) {
        self.symbol = symbol
    }
    
    mutating func seedHistoricalBars(_ bars: [IntradayCandleBar]) {
        guard !bars.isEmpty else { return }
        let sortedBars = bars.sorted { $0.bucketStartEpoch < $1.bucketStartEpoch }
        
        var mergedDict: [Int: IntradayCandleBar] = [:]
        for bar in sortedBars {
            mergedDict[bar.bucketStartEpoch] = bar
        }
        for existing in oneMinuteBars {
            mergedDict[existing.bucketStartEpoch] = existing
        }
        
        let combined = mergedDict.values.sorted { $0.bucketStartEpoch < $1.bucketStartEpoch }
        self.oneMinuteBars = Array(combined.suffix(maxOneMinuteBars))
        
        self.cumulativePriceVolume = 0.0
        self.cumulativeVolume = 0
        self.intradayHigh = 0
        self.intradayLow = Int.max
        
        for bar in oneMinuteBars {
            let typicalPrice = Double(bar.high + bar.low + bar.close) / 3.0
            self.cumulativePriceVolume += typicalPrice * Double(bar.volume)
            self.cumulativeVolume += bar.volume
            if bar.high > self.intradayHigh { self.intradayHigh = bar.high }
            if bar.low < self.intradayLow { self.intradayLow = bar.low }
        }
    }
    
    mutating func appendTick(_ tick: MarketTickSnapshot) {
        recentTicks.append(tick)
        if recentTicks.count > maxTickWindow {
            recentTicks.removeFirst(recentTicks.count - maxTickWindow)
        }
        
        cumulativePriceVolume += Double(tick.currentPrice) * Double(tick.volume)
        cumulativeVolume += tick.volume
        
        if tick.currentPrice > intradayHigh { intradayHigh = tick.currentPrice }
        if tick.currentPrice < intradayLow { intradayLow = tick.currentPrice }
        
        let epochSec = Int(tick.timestamp.timeIntervalSince1970)
        let bucketStart = (epochSec / 60) * 60
        
        if let lastIndex = oneMinuteBars.indices.last,
           oneMinuteBars[lastIndex].bucketStartEpoch == bucketStart {
            oneMinuteBars[lastIndex].high = max(oneMinuteBars[lastIndex].high, tick.currentPrice)
            oneMinuteBars[lastIndex].low = min(oneMinuteBars[lastIndex].low, tick.currentPrice)
            oneMinuteBars[lastIndex].close = tick.currentPrice
            oneMinuteBars[lastIndex].volume += tick.volume
        } else {
            let newBar = IntradayCandleBar(
                bucketStartEpoch: bucketStart,
                open: tick.currentPrice,
                high: tick.currentPrice,
                low: tick.currentPrice,
                close: tick.currentPrice,
                volume: tick.volume
            )
            oneMinuteBars.append(newBar)
            if oneMinuteBars.count > maxOneMinuteBars {
                oneMinuteBars.removeFirst(oneMinuteBars.count - maxOneMinuteBars)
            }
        }
    }
    
    func candles(for timeframe: CandleTimeframeOption) -> [IntradayCandleBar] {
        let stepMinutes: Int
        switch timeframe {
        case .min1: stepMinutes = 1
        case .min3: stepMinutes = 3
        case .min5: stepMinutes = 5
        case .min20: stepMinutes = 20
        }
        
        if stepMinutes == 1 {
            return oneMinuteBars
        }
        
        let stepSeconds = stepMinutes * 60
        var aggregated: [IntradayCandleBar] = []
        
        for bar in oneMinuteBars {
            let bucket = (bar.bucketStartEpoch / stepSeconds) * stepSeconds
            if let lastIdx = aggregated.indices.last, aggregated[lastIdx].bucketStartEpoch == bucket {
                aggregated[lastIdx].high = max(aggregated[lastIdx].high, bar.high)
                aggregated[lastIdx].low = min(aggregated[lastIdx].low, bar.low)
                aggregated[lastIdx].close = bar.close
                aggregated[lastIdx].volume += bar.volume
            } else {
                aggregated.append(
                    IntradayCandleBar(
                        bucketStartEpoch: bucket,
                        open: bar.open,
                        high: bar.high,
                        low: bar.low,
                        close: bar.close,
                        volume: bar.volume
                    )
                )
            }
        }
        return aggregated
    }
    func intradayVWAP() -> Double {
        guard cumulativeVolume > 0 else {
            return Double(recentTicks.last?.currentPrice ?? 0)
        }
        return cumulativePriceVolume / Double(cumulativeVolume)
    }
    
    func vwapDeviationPercent() -> Double {
        guard let currentPrice = recentTicks.last?.currentPrice, currentPrice > 0 else { return 0.0 }
        let vwap = intradayVWAP()
        guard vwap > 0 else { return 0.0 }
        return ((Double(currentPrice) - vwap) / vwap) * 100.0
    }
    
    func sellToBuyWallRatio() -> Double {
        guard let latest = recentTicks.last, latest.totalBidVolume > 0 else { return 0.0 }
        return Double(latest.totalAskVolume) / Double(latest.totalBidVolume)
    }
    
    func participantSentiment() -> (score: Int, regime: MarketSentimentRegime) {
        let pressure = recentBuyPressure(seconds: 20)
        let defense = priceDefenseRatio(seconds: 60)
        let cancelRate = pureBidCancellationRate(seconds: 5.0)
        let vwapDev = vwapDeviationPercent()
        let wallRatio = sellToBuyWallRatio()
        
        let pressurePoints = min(40.0, max(0.0, pressure * 40.0))
        let defensePoints = min(20.0, max(0.0, defense * 20.0))
        let normalizedOrderFlow = wallRatio > 0 ? min(1.0, max(0.0, (1.0 / wallRatio) / 2.0)) : 0.5
        let orderBookPoints = normalizedOrderFlow * 20.0
        let vwapPoints = min(20.0, max(0.0, ((vwapDev + 2.0) / 4.0) * 20.0))
        let spoofPenalty = min(15.0, max(0.0, cancelRate * 30.0))
        
        let rawScore = pressurePoints + defensePoints + orderBookPoints + vwapPoints - spoofPenalty
        let clampedScore = min(100, max(0, Int(rawScore.rounded())))
        
        let regime: MarketSentimentRegime
        switch clampedScore {
        case ..<25: regime = .panicSell
        case 25..<45: regime = .bearishCaution
        case 45..<68: regime = .neutral
        case 68..<86: regime = .bullishConviction
        default: regime = .extremeFOMO
        }
        return (clampedScore, regime)
    }
    
    /// 선택된 분봉(1·3·5분봉)의 캔들 종가를 기준으로 3이평, 5이평, 20이평선의 기울기 각도(°)를 반환하는 메서드
    func movingAverageAngles(timeframe: CandleTimeframeOption = .min1) -> (ma3: Double, ma5: Double, ma20: Double) {
        let targetBars = candles(for: timeframe)
        let closes = targetBars.map { Double($0.close) }
        return (
            ma3: computeSingleMAAngle(closes: closes, period: 3),
            ma5: computeSingleMAAngle(closes: closes, period: 5),
            ma20: computeSingleMAAngle(closes: closes, period: 20)
        )
    }
    
    private func computeSingleMAAngle(closes: [Double], period: Int) -> Double {
        guard closes.count >= period + 1 else { return 0.0 }
        let currentSlice = closes.suffix(period)
        let prevSlice = closes.dropLast().suffix(period)
        
        let currentMA = currentSlice.reduce(0.0, +) / Double(period)
        let prevMA = prevSlice.reduce(0.0, +) / Double(period)
        guard prevMA > 0 else { return 0.0 }
        
        let pctChange = ((currentMA - prevMA) / prevMA) * 100.0
        let radians = atan(pctChange / 0.15)
        return radians * (180.0 / .pi)
    }
    
    func recentBuyPressure(seconds: TimeInterval = 15) -> Double {
        guard let latestTime = recentTicks.last?.timestamp else { return 0.0 }
        let cutoff = latestTime.addingTimeInterval(-seconds)
        let windowTicks = recentTicks.filter { $0.timestamp >= cutoff }
        
        var buyVol = 0
        var totalVol = 0
        for t in windowTicks {
            totalVol += t.volume
            if t.isBuyExecution { buyVol += t.volume }
        }
        guard totalVol > 0 else { return 0.0 }
        return Double(buyVol) / Double(totalVol)
    }
    
    func priceDefenseRatio(seconds: TimeInterval = 60) -> Double {
        guard let latest = recentTicks.last else { return 0.0 }
        let cutoff = latest.timestamp.addingTimeInterval(-seconds)
        let windowTicks = recentTicks.filter { $0.timestamp >= cutoff }
        guard let minPrice = windowTicks.map({ $0.currentPrice }).min(),
              let maxPrice = windowTicks.map({ $0.currentPrice }).max(),
              maxPrice > minPrice else { return 1.0 }
        return Double(latest.currentPrice - minPrice) / Double(maxPrice - minPrice)
    }
    
    func pureBidCancellationRate(seconds: TimeInterval = 5.0) -> Double {
        guard let latest = recentTicks.last else { return 0.0 }
        let cutoff = latest.timestamp.addingTimeInterval(-seconds)
        let windowTicks = recentTicks.filter { $0.timestamp >= cutoff }
        guard windowTicks.count >= 2 else { return 0.0 }
        
        var totalBidDrop = 0
        var sellExecutedVol = 0
        var peakBidVol = windowTicks.first?.totalBidVolume ?? 0
        
        for i in 1..<windowTicks.count {
            let prev = windowTicks[i - 1]
            let curr = windowTicks[i]
            if prev.totalBidVolume > peakBidVol { peakBidVol = prev.totalBidVolume }
            if !curr.isBuyExecution { sellExecutedVol += curr.volume }
            if curr.bestBidPrice == prev.bestBidPrice && curr.totalBidVolume < prev.totalBidVolume {
                totalBidDrop += (prev.totalBidVolume - curr.totalBidVolume)
            }
        }
        let pureCanceled = max(0, totalBidDrop - sellExecutedVol)
        guard peakBidVol > 0 else { return 0.0 }
        return min(1.0, Double(pureCanceled) / Double(peakBidVol))
    }
    
    func drawdownFromSessionHigh() -> Double {
        guard let currentPrice = recentTicks.last?.currentPrice, intradayHigh > 0 else { return 0.0 }
        return Double(intradayHigh - currentPrice) / Double(intradayHigh)
    }
}
