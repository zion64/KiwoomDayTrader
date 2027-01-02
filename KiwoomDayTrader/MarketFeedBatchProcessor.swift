// [MarketFeedBatchProcessor.swift - 블럭 1/3]
// ============================================================================
// 파일명: MarketFeedBatchProcessor.swift
// 설명: 80ms 고속 UI 스로틀링 버퍼, 1.5초 주기 캔들 동기화, 정규장 종가 확정 및 ka10001·ka10004·ka10003 공식 시고저·10호가·체결내역 워밍업 모듈
// 변경이력:
// 1. 2026-12-29 19:45, AutoTradingCoordinator에서 실시간 시세 버퍼링·분봉 동기화·정규장 종가 관리 책임을 독립 전담 객체로 분리
// 2. 2026-12-29 21:44, 장 마감 후 1분봉 시고저 역산 오차를 제거하기 위해 ka10001 공식 일간 시고저·기준가 스냅샷(officialQuoteMap) 우선 적용
// 3. 2026-12-29 22:38, 장 마감 후에도 통합(SOR) 10호가 매도·매수 잔량이 표시되도록 ka10004 호가 스냅샷을 SymbolLiveMetrics에 반영
// 4. 2026-12-29 22:57, 장 마감 후 호가창 좌하단 최근 10건 체결내역 및 체결강도 복원을 위해 ka10003 스냅샷(recentTrades · buyPressure) 반영
// 5. 2027-01-01 18:18, 공식 REST 응답을 필드별로 즉시 반영하고 최신 실시간 값은 유지하도록 병합 개선
// 6. 2027-01-02, 주문 가드에 공식 대체 데이터가 아닌 최신 실시간 호가 스냅샷 제공
// ============================================================================

import Foundation
import Combine

/// 실시간 시세·캔들·정규장 종가 및 ka10001·ka10004·ka10003 공식 시고저·10호가·체결내역 스냅샷을 관리하는 전담 클래스
@MainActor
final class MarketFeedBatchProcessor: ObservableObject {
    @Published private(set) var liveMetricsMap: [String: SymbolLiveMetrics] = .init()
    @Published private(set) var liveCandlesMap: [String: [CandleTimeframeOption: [IntradayCandleBar]]] = .init()
    @Published private(set) var regularClosePriceMap: [String: Int] = .init()
    @Published private(set) var symbolReferenceInfoMap: [String: SymbolReferenceInfoTick] = .init()
    @Published private(set) var officialQuoteMap: [String: OfficialStockQuoteSnapshot] = .init()
    
    private var pendingMetricsBuffer: [String: SymbolLiveMetrics] = .init()
    private var pendingTradePrioritySymbols: Set<String> = .init()
    private var pendingLivePriceBuffer: [String: Int] = .init()
    private var latestTickTimestampMap: [String: Date] = .init()
    private var latestOrderBookTickMap: [String: MarketTickSnapshot] = .init()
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
            officialQuoteMap.removeValue(forKey: stale)
            pendingMetricsBuffer.removeValue(forKey: stale)
            pendingTradePrioritySymbols.remove(stale)
            pendingLivePriceBuffer.removeValue(forKey: stale)
            latestTickTimestampMap.removeValue(forKey: stale)
            latestOrderBookTickMap.removeValue(forKey: stale)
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
    
    // [MarketFeedBatchProcessor.swift - 블럭 2/3]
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
                liveMetricsMap[symbol] = enrichMetricsWithOfficialQuote(metrics)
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
        latestOrderBookTickMap[tick.symbol] = tick
        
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

    func latestOrderBookTick(for symbol: String) -> MarketTickSnapshot? {
        latestOrderBookTickMap[symbol]
    }
    
    // [MarketFeedBatchProcessor.swift - 블럭 3/3]
    /// ka10001·ka10004·ka10003 스냅샷과 1분봉을 병렬 조회하고, 완료되는 종목마다 즉시 UI(liveMetricsMap)에 건별 반영하는 메서드
    func warmupHistoricalCandles(for symbols: [String], isAfterRegularClose: Bool) async -> Int {
        guard !symbols.isEmpty else { return 0 }
        await nameResolver.loadFromLocalDatabase(forceReload: false)
        await strategyEngine.updateWatchlist(symbols)
        
        let fetchedQuotes = await nameResolver.streamOfficialQuoteUpdates(for: symbols) { [weak self] update in
            guard let self = self else { return }
            let symbol = update.symbol
            let quote = (self.officialQuoteMap[symbol] ?? .empty(symbol: symbol)).applying(update)
            self.officialQuoteMap[symbol] = quote
            if case .basicInfo(let basicInfo) = update, !basicInfo.stockName.isEmpty {
                self.nameResolver.registerKnownNames([symbol: basicInfo.stockName])
            }
            if let existing = self.pendingMetricsBuffer[symbol] ?? self.liveMetricsMap[symbol] {
                self.liveMetricsMap[symbol] = Self.enrichingMetrics(existing, with: quote)
            } else {
                self.liveMetricsMap[symbol] = self.buildFallbackSeedMetrics(symbol: symbol, official: quote)
            }
        }
        
        guard let chartClient = minuteChartClient else { return fetchedQuotes.count }
        
        let fetchCount = isAfterRegularClose ? 420 : 60
        var warmedCount = 0
        for symbol in symbols {
            let official = officialQuoteMap[symbol]
            if let bars = try? await chartClient.fetchRecent1MinBars(symbol: symbol, count: fetchCount), !bars.isEmpty {
                if let extractedClose = extractTodayRegularClosePrice(from: bars), extractedClose > 0 {
                    regularClosePriceMap[symbol] = extractedClose
                }
                if let initialMetrics = await strategyEngine.seedHistoricalCandles(symbol: symbol, bars: bars) {
                    let resolvedCurrent = (official?.currentPrice ?? 0) > 0 ? official!.currentPrice : initialMetrics.currentPrice
                    let baseSeed = SymbolLiveMetrics(
                        symbol: initialMetrics.symbol,
                        lastUpdated: initialMetrics.lastUpdated,
                        currentPrice: resolvedCurrent,
                        intradayOpenPrice: official?.openPrice ?? 0,
                        intradayHighPrice: official?.highPrice ?? 0,
                        intradayLowPrice: official?.lowPrice ?? 0,
                        vwapPrice: initialMetrics.vwapPrice,
                        vwapDeviationPercent: initialMetrics.vwapDeviationPercent,
                        angleMA3: initialMetrics.angleMA3,
                        angleMA5: initialMetrics.angleMA5,
                        angleMA20: initialMetrics.angleMA20,
                        bidAskRatio: 0.0,
                        buyPressure: official?.buyPressure ?? 0.0,
                        defenseRatio: 1.0,
                        cancellationRate: 0.0,
                        sentimentScore: 50,
                        sentimentRegime: .neutral,
                        totalAskVolume: official?.totalAskVolume ?? 0,
                        totalBidVolume: official?.totalBidVolume ?? 0,
                        askLevels: official?.askLevels ?? .init(),
                        bidLevels: official?.bidLevels ?? .init(),
                        recentTrades: official?.recentTrades ?? .init()
                    )
                    if let existing = liveMetricsMap[symbol] {
                        liveMetricsMap[symbol] = enrichMetricsWithOfficialQuote(existing)
                    } else {
                        liveMetricsMap[symbol] = enrichMetricsWithOfficialQuote(baseSeed)
                    }
                }
                liveCandlesMap[symbol] = await strategyEngine.getCandleSnapshot(for: symbol)
                lastCandleSyncTime[symbol] = Date()
                warmedCount += 1
            } else if let official = official {
                liveMetricsMap[symbol] = buildFallbackSeedMetrics(symbol: symbol, official: official)
                warmedCount += 1
            }
        }
        return warmedCount
    }
    
    /// 공식 스냅샷(ka10001+ka10004+ka10003)만으로 초기 SymbolLiveMetrics를 조립해 즉시 호가창을 표시하는 헬퍼 메서드
    private func buildFallbackSeedMetrics(symbol: String, official: OfficialStockQuoteSnapshot) -> SymbolLiveMetrics {
        return SymbolLiveMetrics(
            symbol: symbol,
            lastUpdated: Date(),
            currentPrice: official.currentPrice,
            intradayOpenPrice: official.openPrice,
            intradayHighPrice: official.highPrice,
            intradayLowPrice: official.lowPrice,
            vwapPrice: official.currentPrice,
            vwapDeviationPercent: 0.0,
            angleMA3: 0.0,
            angleMA5: 0.0,
            angleMA20: 0.0,
            bidAskRatio: official.totalAskVolume > 0 ? Double(official.totalBidVolume) / Double(official.totalAskVolume) : 0.0,
            buyPressure: official.buyPressure,
            defenseRatio: 1.0,
            cancellationRate: 0.0,
            sentimentScore: 50,
            sentimentRegime: .neutral,
            totalAskVolume: official.totalAskVolume,
            totalBidVolume: official.totalBidVolume,
            askLevels: official.askLevels,
            bidLevels: official.bidLevels,
            recentTrades: official.recentTrades
        )
    }
    
    /// 실시간 0B/0D 데이터가 없을 때 ka10001 공식 시고저, ka10004 10호가 잔량 및 ka10003 체결내역을 보강하는 헬퍼 메서드
    private func enrichMetricsWithOfficialQuote(_ m: SymbolLiveMetrics) -> SymbolLiveMetrics {
        guard let official = officialQuoteMap[m.symbol] else { return m }
        return Self.enrichingMetrics(m, with: official)
    }

    static func enrichingMetrics(
        _ m: SymbolLiveMetrics,
        with official: OfficialStockQuoteSnapshot
    ) -> SymbolLiveMetrics {
        let openVal = m.intradayOpenPrice > 0 ? m.intradayOpenPrice : official.openPrice
        let highVal = m.intradayHighPrice > 0 ? m.intradayHighPrice : official.highPrice
        let lowVal = m.intradayLowPrice > 0 ? m.intradayLowPrice : official.lowPrice
        let asks = m.askLevels.isEmpty ? official.askLevels : m.askLevels
        let bids = m.bidLevels.isEmpty ? official.bidLevels : m.bidLevels
        let totAsk = m.totalAskVolume > 0 ? m.totalAskVolume : official.totalAskVolume
        let totBid = m.totalBidVolume > 0 ? m.totalBidVolume : official.totalBidVolume
        let ratio = m.bidAskRatio > 0
            ? m.bidAskRatio
            : (totAsk > 0 ? Double(totBid) / Double(totAsk) : 0)
        let trades = m.recentTrades.isEmpty ? official.recentTrades : m.recentTrades
        let pressure = m.buyPressure > 0 ? m.buyPressure : official.buyPressure
        
        return SymbolLiveMetrics(
            symbol: m.symbol,
            lastUpdated: m.lastUpdated,
            currentPrice: m.currentPrice > 0 ? m.currentPrice : official.currentPrice,
            intradayOpenPrice: openVal,
            intradayHighPrice: highVal,
            intradayLowPrice: lowVal,
            vwapPrice: m.vwapPrice,
            vwapDeviationPercent: m.vwapDeviationPercent,
            angleMA3: m.angleMA3,
            angleMA5: m.angleMA5,
            angleMA20: m.angleMA20,
            bidAskRatio: ratio,
            buyPressure: pressure,
            defenseRatio: m.defenseRatio,
            cancellationRate: m.cancellationRate,
            sentimentScore: m.sentimentScore,
            sentimentRegime: m.sentimentRegime,
            totalAskVolume: totAsk,
            totalBidVolume: totBid,
            askLevels: asks,
            bidLevels: bids,
            recentTrades: trades
        )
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
