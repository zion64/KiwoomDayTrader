// ============================================================================
// 파일명: IntradayCandleBar.swift
// 생성일시: 2026-12-25 22:20:00
// 설명: 실시간 틱 및 과거 분봉 데이터를 집계하고 이동평균선(MA3·MA5·MA20) 및 장중 누적 VWAP 시계열을 산출하는 모듈
// ============================================================================

import Foundation

/// 장중 분봉 캔들 데이터 모델
nonisolated struct IntradayCandleBar: Identifiable, Sendable {
    var id: Int { bucketStartEpoch }
    let bucketStartEpoch: Int
    let open: Int
    var high: Int
    var low: Int
    var close: Int
    var volume: Int
}

/// 실시간 캔들 집계 및 이동평균선(MA3, MA5, MA20) 추세 각도 계산기
nonisolated struct MultiTimeframeTrendTracker: Sendable {
    private var bars1Min: [IntradayCandleBar] = []
    private var bars3Min: [IntradayCandleBar] = []
    private var bars5Min: [IntradayCandleBar] = []
    private var bars20Min: [IntradayCandleBar] = []
    private let maxBarsCount: Int = 60
    
    /// 지정된 타임프레임의 최근 캔들 배열을 시간순으로 반환하는 메서드
    func bars(for timeframe: CandleTimeframeOption) -> [IntradayCandleBar] {
        switch timeframe {
        case .min1: return bars1Min
        case .min3: return bars3Min
        case .min5: return bars5Min
        case .min20: return bars20Min
        }
    }
    
    /// 과거 1분봉 캔들 목록을 일괄 주입하여 초기 차트와 이동평균선을 즉시 워밍업하는 메서드
    mutating func seedHistorical1MinBars(_ historicalBars: [IntradayCandleBar]) {
        bars1Min.removeAll()
        bars3Min.removeAll()
        bars5Min.removeAll()
        bars20Min.removeAll()
        
        for bar in historicalBars.sorted(by: { $0.bucketStartEpoch < $1.bucketStartEpoch }) {
            mergeBar(&bars1Min, intervalSeconds: 60, source: bar)
            mergeBar(&bars3Min, intervalSeconds: 180, source: bar)
            mergeBar(&bars5Min, intervalSeconds: 300, source: bar)
            mergeBar(&bars20Min, intervalSeconds: 1200, source: bar)
        }
    }
    
    /// 신규 틱 데이터를 1·3·5·20분봉 캔들에 동시 반영하는 메서드
    mutating func appendTick(_ tick: MarketTickSnapshot) {
        let epoch = Int(tick.timestamp.timeIntervalSince1970)
        let syntheticBar = IntradayCandleBar(
            bucketStartEpoch: epoch,
            open: tick.currentPrice,
            high: tick.currentPrice,
            low: tick.currentPrice,
            close: tick.currentPrice,
            volume: tick.volume
        )
        mergeBar(&bars1Min, intervalSeconds: 60, source: syntheticBar)
        mergeBar(&bars3Min, intervalSeconds: 180, source: syntheticBar)
        mergeBar(&bars5Min, intervalSeconds: 300, source: syntheticBar)
        mergeBar(&bars20Min, intervalSeconds: 1200, source: syntheticBar)
    }
    
    /// 1분봉 종가 기준 3이평선(MA3), 5이평선(MA5), 20이평선(MA20) 각각의 우상향 추세 각도(Degree)를 반환하는 메서드
    func movingAverageAngles() -> (ma3: Double, ma5: Double, ma20: Double) {
        let angle3 = calculateMASlopeAngle(bars: bars1Min, period: 3, lookbackPoints: 3)
        let angle5 = calculateMASlopeAngle(bars: bars1Min, period: 5, lookbackPoints: 3)
        let angle20 = calculateMASlopeAngle(bars: bars1Min, period: 20, lookbackPoints: 3)
        return (angle3, angle5, angle20)
    }
    
    /// 특정 캔들 배열에서 지정된 기간(period)의 이동평균선 시계열을 계산하여 반환하는 정적 헬퍼 메서드
    static func movingAverageSeries(bars: [IntradayCandleBar], period: Int) -> [Double?] {
        guard period > 0 else { return Array(repeating: nil, count: bars.count) }
        var result: [Double?] = []
        result.reserveCapacity(bars.count)
        
        for idx in bars.indices {
            if idx + 1 < period {
                result.append(nil)
            } else {
                let start = idx - period + 1
                let sum = bars[start...idx].reduce(0.0) { $0 + Double($1.close) }
                result.append(sum / Double(period))
            }
        }
        return result
    }
    
    /// 캔들 배열의 각 봉 시점별 누적 거래량가중평균가격(VWAP) 시계열을 계산하여 반환하는 정적 헬퍼 메서드
    static func vwapSeries(bars: [IntradayCandleBar]) -> [Double?] {
        var result: [Double?] = []
        result.reserveCapacity(bars.count)
        var cumulativePV = 0.0
        var cumulativeVol = 0.0
        
        for bar in bars {
            let typicalPrice = Double(bar.high + bar.low + bar.close) / 3.0
            let vol = Double(max(1, bar.volume))
            cumulativePV += typicalPrice * vol
            cumulativeVol += vol
            result.append(cumulativeVol > 0 ? (cumulativePV / cumulativeVol) : Double(bar.close))
        }
        return result
    }
    
    /// 지정된 타임프레임 배열에 캔들 데이터를 병합하는 내부 헬퍼 메서드
    private func mergeBar(_ bars: inout [IntradayCandleBar], intervalSeconds: Int, source: IntradayCandleBar) {
        let bucket = (source.bucketStartEpoch / intervalSeconds) * intervalSeconds
        
        if let lastIndex = bars.indices.last, bars[lastIndex].bucketStartEpoch == bucket {
            bars[lastIndex].high = max(bars[lastIndex].high, source.high)
            bars[lastIndex].low = min(bars[lastIndex].low, source.low)
            bars[lastIndex].close = source.close
            bars[lastIndex].volume += source.volume
        } else {
            let newBar = IntradayCandleBar(
                bucketStartEpoch: bucket,
                open: source.open,
                high: source.high,
                low: source.low,
                close: source.close,
                volume: source.volume
            )
            bars.append(newBar)
            if bars.count > maxBarsCount {
                bars.removeFirst(bars.count - maxBarsCount)
            }
        }
    }
    
    /// 이동평균선(MA) 최근 N개 포인트의 기울기를 기준가 대비 수익률(1봉당 0.08% 상승 = 45도 기준)로 정규화하여 각도(°)로 반환하는 메서드
    private func calculateMASlopeAngle(bars: [IntradayCandleBar], period: Int, lookbackPoints: Int) -> Double {
        let maValues = Self.movingAverageSeries(bars: bars, period: period).compactMap { $0 }
        let slice = Array(maValues.suffix(lookbackPoints))
        guard slice.count >= 2, let baseMA = slice.first, baseMA > 0 else {
            return 0.0
        }
        
        let n = Double(slice.count)
        var sumX = 0.0
        var sumY = 0.0
        var sumXY = 0.0
        var sumXX = 0.0
        
        for (idx, val) in slice.enumerated() {
            let x = Double(idx)
            let normalizedY = (((val - baseMA) / baseMA) * 100.0) / 0.08
            sumX += x
            sumY += normalizedY
            sumXY += x * normalizedY
            sumXX += x * x
        }
        
        let denominator = (n * sumXX) - (sumX * sumX)
        guard abs(denominator) > 0.00001 else { return 0.0 }
        
        let slope = ((n * sumXY) - (sumX * sumY)) / denominator
        let radians = atan(slope)
        return radians * (180.0 / .pi)
    }
}
