// [BasketStrategyEngine.swift - 블럭 1/2]
// ============================================================================
// 파일명: BasketStrategyEngine.swift
// 설명: 바스켓 종목의 실시간 시세 컨텍스트, 선택된 기준 분봉(기본값: 3분봉) 이평 각도·VWAP·매매심리·10호가·당일 공식 OHLC·실체결 필터링 엔진 모듈
// 변경이력:
// 1. 2026-12-26 16:08, 바스켓 종목 추적, 동적 전략 실행 및 실시간 지표·심리·10호가·캔들 산출 엔진 구현
// 2. 2026-12-27 17:18, 장시간 가동 시 메모리·CPU 누적 방지를 위해 바스켓 제외 종목 컨텍스트 정리 및 UI용 지표·캔들 분리 산출 최적화
// 3. 2026-12-29 08:35, 10호가 좌하단 최근 체결 테이블에 체결량 0인 호가 단독 갱신 스냅샷이 표시되지 않도록 volume > 0 실체결 필터링 적용
// 4. 2026-12-29 17:22, 키움 0B 실시간 체결에서 수신한 당일 공식 시가(16)·고가(17)·저가(18)를 SymbolLiveMetrics에 전달하도록 연결
// ============================================================================

import Foundation

/// 바스켓 종목 추적, 동적 전략 실행 및 실시간 지표·심리·10호가·캔들 산출 엔진 액터
actor BasketStrategyEngine {
    private var watchlist: Set<String>
    private var contexts: [String: SymbolMarketContext] = .init()
    private var entryPrices: [String: Int] = .init()
    private var highestPricesSinceEntry: [String: Int] = .init()
    private var activeStrategy: TradingStrategyProtocol
    private var activeAngleTimeframe: CandleTimeframeOption = .min3
    private let stateActor: TradingStateActor
    
    /// 초기 감시종목 바스켓, 기본 매매 전략 및 전역 상태 액터를 주입받아 엔진을 초기화하는 생성자
    init(initialSymbols: [String], strategy: TradingStrategyProtocol, stateActor: TradingStateActor) {
        self.watchlist = Set(initialSymbols)
        self.activeStrategy = strategy
        self.stateActor = stateActor
        for symbol in initialSymbols {
            self.contexts[symbol] = SymbolMarketContext(symbol: symbol)
        }
    }
    
    /// 런타임 중 활성화된 매매 전략 알고리즘과 이평선 각도 기준 분봉을 교체하는 메서드
    func updateStrategy(_ newStrategy: TradingStrategyProtocol, angleTimeframe: CandleTimeframeOption? = nil) {
        self.activeStrategy = newStrategy
        if let tf = angleTimeframe {
            self.activeAngleTimeframe = tf
        }
    }
    
    /// 감시 대상 관심종목 바스켓 리스트를 갱신하고 제외된 종목의 컨텍스트 메모리를 즉시 회수하는 메서드
    func updateWatchlist(_ symbols: [String]) {
        let nextSet = Set(symbols)
        self.watchlist = nextSet
        for symbol in nextSet where contexts[symbol] == nil {
            contexts[symbol] = SymbolMarketContext(symbol: symbol)
        }
        let staleSymbols = contexts.keys.filter { !nextSet.contains($0) }
        for stale in staleSymbols {
            contexts.removeValue(forKey: stale)
            entryPrices.removeValue(forKey: stale)
            highestPricesSinceEntry.removeValue(forKey: stale)
        }
    }
    
    /// 외부에서 조회한 과거 1분봉 캔들을 주입하고 초기 지표 스냅샷을 반환하는 메서드
    func seedHistoricalCandles(symbol: String, bars: [IntradayCandleBar]) -> SymbolLiveMetrics? {
        var context = contexts[symbol] ?? SymbolMarketContext(symbol: symbol)
        context.seedHistoricalBars(bars)
        contexts[symbol] = context
        
        guard let lastBar = bars.last else { return nil }
        let angles = context.movingAverageAngles(timeframe: activeAngleTimeframe)
        let vwap = context.intradayVWAP()
        let deviation = vwap > 0 ? ((Double(lastBar.close) - vwap) / vwap) * 100.0 : 0.0
        
        let firstOpen = bars.first(where: { $0.open > 0 })?.open ?? lastBar.open
        let highVal = bars.map { $0.high }.max() ?? lastBar.high
        let lowVal = bars.filter { $0.low > 0 }.map { $0.low }.min() ?? lastBar.low
        
        return SymbolLiveMetrics(
            symbol: symbol,
            lastUpdated: Date(timeIntervalSince1970: TimeInterval(lastBar.bucketStartEpoch)),
            currentPrice: lastBar.close,
            intradayOpenPrice: firstOpen,
            intradayHighPrice: highVal,
            intradayLowPrice: lowVal,
            vwapPrice: Int(vwap.rounded()),
            vwapDeviationPercent: deviation,
            angleMA3: angles.ma3,
            angleMA5: angles.ma5,
            angleMA20: angles.ma20,
            bidAskRatio: 0.0,
            buyPressure: 0.0,
            defenseRatio: 1.0,
            cancellationRate: 0.0,
            sentimentScore: 50,
            sentimentRegime: .neutral,
            totalAskVolume: 0,
            totalBidVolume: 0,
            askLevels: .init(),
            bidLevels: .init(),
            recentTrades: .init()
        )
    }
    
    /// 특정 종목의 4개 타임프레임(1·3·5·20분봉) 최근 캔들(최대 120봉)만 사전에 담아 반환하는 메서드
    func getCandleSnapshot(for symbol: String) -> [CandleTimeframeOption: [IntradayCandleBar]] {
        guard let context = contexts[symbol] else { return .init() }
        var result: [CandleTimeframeOption: [IntradayCandleBar]] = .init()
        for tf in CandleTimeframeOption.allCases {
            result[tf] = Array(context.candles(for: tf).suffix(120))
        }
        return result
    }
    // [BasketStrategyEngine.swift - 블럭 2/2]
    /// 수신된 실시간 틱을 반영하여 매매 시그널과 함께 UI 스로틀링 버퍼용 최신 지표 스냅샷을 반환하는 메서드
    func processIncomingTickWithMetrics(_ tick: MarketTickSnapshot) async -> (signal: TradeSignal, metrics: SymbolLiveMetrics?) {
        guard watchlist.contains(tick.symbol) else { return (.hold, nil) }
        
        var context = contexts[tick.symbol] ?? SymbolMarketContext(symbol: tick.symbol)
        context.appendTick(tick)
        contexts[tick.symbol] = context
        
        let metrics = buildLiveMetrics(from: context, latestTick: tick)
        let holdings = await stateActor.getAllHoldings()
        let currentQty = holdings[tick.symbol] ?? 0
        
        if currentQty > 0 {
            let entryPrice = entryPrices[tick.symbol] ?? tick.currentPrice
            let prevHigh = highestPricesSinceEntry[tick.symbol] ?? max(entryPrice, tick.currentPrice)
            let updatedHigh = max(prevHigh, tick.currentPrice)
            highestPricesSinceEntry[tick.symbol] = updatedHigh
            
            guard await stateActor.canExecuteOrder(for: tick.symbol) else {
                return (.hold, metrics)
            }
            
            let exitSignal = activeStrategy.evaluateExit(
                context: context,
                entryPrice: entryPrice,
                highestPriceSinceEntry: updatedHigh,
                currentQty: currentQty
            )
            return (exitSignal, metrics)
        } else {
            highestPricesSinceEntry.removeValue(forKey: tick.symbol)
            guard await stateActor.canExecuteOrder(for: tick.symbol) else {
                return (.hold, metrics)
            }
            let entrySignal = activeStrategy.evaluateEntry(context: context)
            return (entrySignal, metrics)
        }
    }
    
    /// 매수 체결 완료 시 종목의 진입 평균단가와 초기 최고가를 기록하는 메서드
    func recordEntryFill(symbol: String, filledPrice: Int) {
        entryPrices[symbol] = filledPrice
        highestPricesSinceEntry[symbol] = filledPrice
    }
    
    /// 현재 시세 컨텍스트에서 UI 현황판용 실시간 지표·매매심리·10호가창·당일 공식 시고저·실체결 스냅샷을 조립하는 내부 헬퍼 메서드
    private func buildLiveMetrics(from context: SymbolMarketContext, latestTick: MarketTickSnapshot) -> SymbolLiveMetrics {
        let angles = context.movingAverageAngles(timeframe: activeAngleTimeframe)
        let vwap = context.intradayVWAP()
        let deviation = vwap > 0 ? ((Double(latestTick.currentPrice) - vwap) / vwap) * 100.0 : 0.0
        let bidAskRatio = latestTick.totalAskVolume > 0
        ? Double(latestTick.totalBidVolume) / Double(latestTick.totalAskVolume)
        : 0.0
        let sentiment = context.participantSentiment()
        
        let latestTenTrades = context.recentTicks
            .filter { $0.volume > 0 }
            .suffix(10)
            .reversed()
            .map { tick in
                RecentTradeTickRecord(
                    price: tick.currentPrice,
                    volume: tick.volume,
                    isBuyExecution: tick.isBuyExecution
                )
            }
        
        return SymbolLiveMetrics(
            symbol: context.symbol,
            lastUpdated: latestTick.timestamp,
            currentPrice: latestTick.currentPrice,
            intradayOpenPrice: latestTick.intradayOpenPrice,
            intradayHighPrice: latestTick.intradayHighPrice,
            intradayLowPrice: latestTick.intradayLowPrice,
            vwapPrice: Int(vwap.rounded()),
            vwapDeviationPercent: deviation,
            angleMA3: angles.ma3,
            angleMA5: angles.ma5,
            angleMA20: angles.ma20,
            bidAskRatio: bidAskRatio,
            buyPressure: context.recentBuyPressure(seconds: 15),
            defenseRatio: context.priceDefenseRatio(seconds: 60),
            cancellationRate: context.pureBidCancellationRate(seconds: 5.0),
            sentimentScore: sentiment.score,
            sentimentRegime: sentiment.regime,
            totalAskVolume: latestTick.totalAskVolume,
            totalBidVolume: latestTick.totalBidVolume,
            askLevels: latestTick.askLevels,
            bidLevels: latestTick.bidLevels,
            recentTrades: latestTenTrades
        )
    }
}
