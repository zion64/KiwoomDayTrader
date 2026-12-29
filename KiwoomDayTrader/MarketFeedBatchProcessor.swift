// [MarketFeedBatchProcessor.swift - 블럭 1/1]
// ============================================================================
// 파일명: MarketFeedBatchProcessor.swift
// 설명: 80ms 고속 UI 스로틀링 버퍼, 1.5초 주기 캔들 동기화, 정규장 종가(regularClosePriceMap) 확정 및 과거 분봉 워밍업 전담 모듈
// 변경이력:
// 1. 2026-12-29 19:45, AutoTradingCoordinator에서 실시간 시세 버퍼링·분봉 동기화·정규장 종가 관리 책임을 독립 전담 객체로 분리
// ============================================================================

import Foundation
import Combine

/// 실시간 시세·캔들·정규장 종가 스냅샷을 80ms 배치 주기로 관리하고 과거 분봉 워밍업을 전담하는 클래스
@MainActor
final class MarketFeedBatchProcessor: ObservableObject {
    @Published private(set) var liveMetricsMap: [String: SymbolLiveMetrics] = .init()
    @Published private(set) var liveCandlesMap: [String: [CandleTimeframeOption: [IntradayCandleBar]]] = .init()
    @Published private(set) var regularClosePriceMap: [String: Int] = .init()
    @Published private(set) var symbolReferenceInfoMap: [String: SymbolReferenceInfoTick] = .init()
    
    private var pendingMetricsBuffer: [String: SymbolLiveMetrics] = .init()
    private var pendingTradePrioritySymbols: Set<String> = .init()
    private var pendingLivePriceBuffer: [String: Int] = .init()
    private var latestTickTimestampMap: [String: Date] = .init()
    private var lastCandleSyncTime: [String: Date] = .init()
    private var uiFlushTask: Task<Void, Never>?
    
    private let strategyEngine: BasketStrategyEngine
    private let minuteChartClient: MinuteChartQueryingProtocol?
    private let nameResolver: StockNameResolver
    private let seoulTimeZone = TimeZone(identifier: "Asia/Seoul")!
    
    /// 전략 엔진, 분봉 차트 클라이언트 및 종목명 리졸버를 주입받아 초기화하는 생성자
    init(
        strategyEngine: BasketStrategyEngine,
        minuteChartClient: MinuteChartQueryingProtocol?,
        nameResolver: StockNameResolver
    ) {
        self.strategyEngine = strategyEngine
        self.minuteChartClient = minuteChartClient
        self.nameResolver = nameResolver
    }
    
    /// 바스켓에서 제외된 종목의 캐시 및 스로틀링 버퍼를 즉시 정리하여 메모리 누적을 방지하는 메서드
    func pruneStaleSymbols(keeping activeSet: Set<String>) {
        for stale in liveMetricsMap.keys where !activeSet.contains(stale) {
            liveMetricsMap.removeValue(forKey: stale)
            liveCandlesMap.removeValue(forKey: stale)
            regularClosePriceMap.removeValue(forKey: stale)
            symbolReferenceInfoMap.removeValue(forKey: stale)
            pendingMetricsBuffer.removeValue(forKey: stale)
            pendingTradePrioritySymbols.remove(stale)
            pendingLivePriceBuffer.removeValue(forKey: stale)
            latestTickTimestampMap.removeValue(forKey: stale)
            lastCandleSyncTime.removeValue(forKey: stale)
        }
    }
    
    /// 80ms 주기로 대기 중인 현재가 및 지표 버퍼를 UI에 일괄 반영하는 루프를 시작하는 메서드
    func startUIBatchFlushLoop(onPriceBatchFlushed: @escaping @MainActor ([String: Int]) -> Void) {
        uiFlushTask?.cancel()
        uiFlushTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 80_000_000)
                guard let self = self, !Task.isCancelled else { break }
                self.flushPendingUpdates(onPriceBatchFlushed: onPriceBatchFlushed)
            }
        }
    }
    
    /// 배치 플러시 루프를 중단하고 남은 버퍼를 즉시 비우는 메서드
    func stopUIBatchFlushLoop(onPriceBatchFlushed: @escaping @MainActor ([String: Int]) -> Void) {
        uiFlushTask?.cancel()
        uiFlushTask = nil
        flushPendingUpdates(onPriceBatchFlushed: onPriceBatchFlushed)
    }
    
    /// 대기 중인 실시간 현재가 및 지표 배치를 @Published 맵에 즉시 반영하는 헬퍼 메서드
    func flushPendingUpdates(onPriceBatchFlushed: @MainActor ([String: Int]) -> Void) {
        if !pendingLivePriceBuffer.isEmpty {
            let priceBatch = pendingLivePriceBuffer
            pendingLivePriceBuffer.removeAll(keepingCapacity: true)
            onPriceBatchFlushed(priceBatch)
        }
        
        if !pendingMetricsBuffer.isEmpty {
            let metricsBatch = pendingMetricsBuffer
            pendingMetricsBuffer.removeAll(keepingCapacity: true)
            pendingTradePrioritySymbols.removeAll(keepingCapacity: true)
            for (symbol, metrics) in metricsBatch {
                liveMetricsMap[symbol] = metrics
            }
        }
    }
    
    /// 실시간 틱과 산출된 지표 스냅샷을 버퍼에 적재하고 1.5초 주기로 캔들 스냅샷을 동기화하는 메서드
    func recordIncomingTick(
        _ tick: MarketTickSnapshot,
        metrics: SymbolLiveMetrics?,
        isAfterRegularClose: Bool
    ) async {
        let isRealTradeTick = tick.volume > 0
        if isRealTradeTick || pendingLivePriceBuffer[tick.symbol] == nil {
            pendingLivePriceBuffer[tick.symbol] = tick.currentPrice
        }
        latestTickTimestampMap[tick.symbol] = tick.timestamp
        
        if isRealTradeTick, !isAfterRegularClose, tick.currentPrice > 0 {
            regularClosePriceMap[tick.symbol] = tick.currentPrice
        }
        
        if let updatedMetrics = metrics {
            if isRealTradeTick {
                pendingTradePrioritySymbols.insert(tick.symbol)
                pendingMetricsBuffer[tick.symbol] = updatedMetrics
            } else if !pendingTradePrioritySymbols.contains(tick.symbol) {
                pendingMetricsBuffer[tick.symbol] = updatedMetrics
            }
        }
        
        let now = Date()
        if let lastCandleTime = lastCandleSyncTime[tick.symbol] {
            if now.timeIntervalSince(lastCandleTime) >= 1.5 {
                lastCandleSyncTime[tick.symbol] = now
                liveCandlesMap[tick.symbol] = await strategyEngine.getCandleSnapshot(for: tick.symbol)
            }
        } else {
            lastCandleSyncTime[tick.symbol] = now
            liveCandlesMap[tick.symbol] = await strategyEngine.getCandleSnapshot(for: tick.symbol)
        }
    }
    
    /// WebSocket 0g(실시간 주식종목정보: 기준가·상하한가·증거금율·종목상태) 수신 데이터를 저장하는 메서드
    func applySymbolReferenceInfo(_ info: SymbolReferenceInfoTick) {
        symbolReferenceInfoMap[info.symbol] = info
    }
    
    /// 정규장 마감(0s '4'/'8') 이벤트 수신 시 전 종목의 최신 체결가를 공식 정규장 종가로 일괄 확정하는 메서드
    func freezeRegularClosePrices() {
        for (symbol, metrics) in liveMetricsMap where metrics.currentPrice > 0 {
            let latest = pendingLivePriceBuffer[symbol] ?? metrics.currentPrice
            if latest > 0 {
                regularClosePriceMap[symbol] = latest
            }
        }
    }
    
    /// 특정 종목의 최신 버퍼 현재가 또는 지표 현재가를 반환하는 헬퍼 메서드
    func latestKnownPrice(for symbol: String) -> Int? {
        return pendingLivePriceBuffer[symbol] ?? liveMetricsMap[symbol]?.currentPrice
    }
    
    /// 특정 종목의 최신 틱 타임스탬프를 반환하는 헬퍼 메서드
    func latestTickTimestamp(for symbol: String) -> Date? {
        return latestTickTimestampMap[symbol] ?? liveMetricsMap[symbol]?.lastUpdated
    }
    
    /// 과거 1분봉 데이터를 조회하여 이평선 각도·VWAP을 워밍업하고 정규장 마감 이후에는 당일 정규장 종가를 복원하는 메서드
    func warmupHistoricalCandles(for symbols: [String], isAfterRegularClose: Bool) async -> Int {
        guard let chartClient = minuteChartClient, !symbols.isEmpty else { return 0 }
        await nameResolver.resolveSymbols(symbols)
        await strategyEngine.updateWatchlist(symbols)
        
        let fetchCount = isAfterRegularClose ? 420 : 60
        var warmedCount = 0
        for symbol in symbols {
            if let bars = try? await chartClient.fetchRecent1MinBars(symbol: symbol, count: fetchCount), !bars.isEmpty {
                if let extractedClose = extractTodayRegularClosePrice(from: bars), extractedClose > 0 {
                    regularClosePriceMap[symbol] = extractedClose
                }
                if let initialMetrics = await strategyEngine.seedHistoricalCandles(symbol: symbol, bars: bars) {
                    if let existing = liveMetricsMap[symbol] {
                        liveMetricsMap[symbol] = SymbolLiveMetrics(
                            symbol: existing.symbol,
                            lastUpdated: existing.lastUpdated,
                            currentPrice: existing.currentPrice,
                            intradayOpenPrice: existing.intradayOpenPrice > 0 ? existing.intradayOpenPrice : initialMetrics.intradayOpenPrice,
                            intradayHighPrice: existing.intradayHighPrice > 0 ? existing.intradayHighPrice : initialMetrics.intradayHighPrice,
                            intradayLowPrice: existing.intradayLowPrice > 0 ? existing.intradayLowPrice : initialMetrics.intradayLowPrice,
                            vwapPrice: initialMetrics.vwapPrice,
                            vwapDeviationPercent: initialMetrics.vwapDeviationPercent,
                            angleMA3: initialMetrics.angleMA3,
                            angleMA5: initialMetrics.angleMA5,
                            angleMA20: initialMetrics.angleMA20,
                            bidAskRatio: existing.bidAskRatio,
                            buyPressure: existing.buyPressure,
                            defenseRatio: existing.defenseRatio,
                            cancellationRate: existing.cancellationRate,
                            sentimentScore: existing.sentimentScore,
                            sentimentRegime: existing.sentimentRegime,
                            totalAskVolume: existing.totalAskVolume,
                            totalBidVolume: existing.totalBidVolume,
                            askLevels: existing.askLevels,
                            bidLevels: existing.bidLevels,
                            recentTrades: existing.recentTrades
                        )
                    } else {
                        liveMetricsMap[symbol] = initialMetrics
                    }
                }
                liveCandlesMap[symbol] = await strategyEngine.getCandleSnapshot(for: symbol)
                lastCandleSyncTime[symbol] = Date()
                warmedCount += 1
            }
        }
        return warmedCount
    }
    
    /// 당일 1분봉 배열에서 정규장 마감 시각(단축·지연 개장일 반영, 기본 15:30 KST) 이전 마지막 봉의 종가를 추출하는 헬퍼 메서드
    private func extractTodayRegularClosePrice(from bars: [IntradayCandleBar]) -> Int? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = seoulTimeZone
        let now = Date()
        let todayComps = cal.dateComponents([.year, .month, .day], from: now)
        let customSchedule = KRXMarketHolidayCalendar.customTradingSchedule(for: now)
        let closeMinutes = customSchedule.map { $0.closeHour * 60 + $0.closeMinute } ?? (15 * 60 + 30)
        let regularBars = bars.filter { bar in
            let barDate = Date(timeIntervalSince1970: TimeInterval(bar.bucketStartEpoch))
            let bComps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: barDate)
            guard bComps.year == todayComps.year,
                  bComps.month == todayComps.month,
                  bComps.day == todayComps.day else {
                return false
            }
            let barMinutes = (bComps.hour ?? 0) * 60 + (bComps.minute ?? 0)
            return barMinutes <= closeMinutes
        }
        return regularBars.last?.close
    }
}
