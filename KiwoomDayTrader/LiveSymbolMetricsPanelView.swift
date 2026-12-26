// ============================================================================
// 파일명: LiveSymbolMetricsPanelView.swift
// 생성일시: 2026-12-26 11:24:00
// 설명: 바스켓 감시 종목별 기준가·현재가·VWAP, 선택된 기준 분봉(1·3·5분봉) 이평 각도 및 10호가 호가창 뷰 모듈
// ============================================================================

import SwiftUI

/// 바스켓 종목별 실시간 전략 지표, 매매심리 및 10호가 호가창 현황판 뷰 구조체
struct LiveSymbolMetricsPanelView: View {
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var coordinator: AutoTradingCoordinator
    @ObservedObject var nameResolver: StockNameResolver
    @ObservedObject var viewModel: TradingDashboardViewModel
    
    @State private var toggledOrderBookSymbols: Set<String> = []
    @State private var showAllOrderBooks: Bool = true
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            panelHeaderView
            
            if viewModel.watchlist.isEmpty {
                Text("감시 바스켓에 등록된 종목이 없습니다.")
                    .scaledFont(size: 12, scale: fontScale)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 12)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 340 * fontScale), spacing: 12)], spacing: 12) {
                        ForEach(viewModel.watchlist, id: \.self) { symbol in
                            symbolMetricCard(symbol: symbol)
                        }
                    }
                }
            }
        }
        .padding(16)
    }
    
    private var panelHeaderView: some View {
        HStack(spacing: 8) {
            Text("감시 바스켓 실시간 지표 & 10호가 모니터링")
                .scaledFont(size: 14, weight: .bold, scale: fontScale)
            
            Spacer()
            
            Button {
                showAllOrderBooks.toggle()
                toggledOrderBookSymbols.removeAll()
            } label: {
                Label(
                    showAllOrderBooks ? "전체 호가창 접기" : "전체 호가창 펼치기",
                    systemImage: showAllOrderBooks ? "rectangle.compress.vertical" : "rectangle.expand.vertical"
                )
                .scaledFont(size: 10, weight: .semibold, scale: fontScale)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            
            Text("활성 전략: \(viewModel.selectedStrategyMode.rawValue)")
                .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                .foregroundColor(.accentColor)
        }
    }
    
    private func symbolMetricCard(symbol: String) -> some View {
        let metrics = coordinator.liveMetricsMap[symbol]
        let stockName = nameResolver.displayName(for: symbol)
        let isMuted = coordinator.mutedSymbols.contains(symbol)
        let basePrice = resolveBasePrice(for: symbol)
        let isOrderBookVisible = showAllOrderBooks != toggledOrderBookSymbols.contains(symbol)
        
        return VStack(alignment: .leading, spacing: 8) {
            cardTitleRow(
                symbol: symbol,
                stockName: stockName,
                isMuted: isMuted,
                isOrderBookVisible: isOrderBookVisible
            )
            
            cardPriceRow(metrics: metrics, basePrice: basePrice)
            
            if let m = metrics {
                sentimentGaugeView(score: m.sentimentScore, regime: m.sentimentRegime)
            }
            
            Divider()
            
            cardMovingAverageRow(metrics: metrics)
            cardFilterMetricsRow(metrics: metrics)
            
            if isOrderBookVisible, let m = metrics, (!m.askLevels.isEmpty || !m.bidLevels.isEmpty) {
                Divider()
                OrderBook10LevelView(
                    metrics: m,
                    basePrice: basePrice,
                    fontScale: fontScale
                )
            }
        }
        .padding(12)
        .opacity(isMuted ? 0.78 : 1.0)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isMuted ? Color.orange.opacity(0.45) : Color.secondary.opacity(0.25), lineWidth: 1)
        )
    }
    
    private func cardTitleRow(symbol: String, stockName: String, isMuted: Bool, isOrderBookVisible: Bool) -> some View {
        HStack(spacing: 6) {
            Text(stockName)
                .scaledFont(size: 13, weight: .bold, scale: fontScale)
                .foregroundColor(isMuted ? .secondary : .primary)
            Text("(\(symbol))")
                .scaledFont(size: 11, design: .monospaced, scale: fontScale)
                .foregroundColor(.secondary)
            
            Spacer()
            
            Button {
                if toggledOrderBookSymbols.contains(symbol) {
                    toggledOrderBookSymbols.remove(symbol)
                } else {
                    toggledOrderBookSymbols.insert(symbol)
                }
            } label: {
                Text(isOrderBookVisible ? "10호가 ▲" : "10호가 ▼")
                    .scaledFont(size: 10, weight: .semibold, scale: fontScale)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.14)))
                    .foregroundColor(.primary)
            }
            .buttonStyle(.plain)
            
            Button {
                coordinator.toggleMuteSymbol(symbol)
            } label: {
                Label(
                    isMuted ? "매수 중지됨" : "매수 활성",
                    systemImage: isMuted ? "pause.circle.fill" : "play.circle.fill"
                )
                .scaledFont(size: 10, weight: .bold, scale: fontScale)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(isMuted ? Color.orange.opacity(0.18) : Color.green.opacity(0.15))
                )
                .foregroundColor(isMuted ? .orange : .green)
            }
            .buttonStyle(.plain)
        }
    }
    
    @ViewBuilder
    private func cardPriceRow(metrics: SymbolLiveMetrics?, basePrice: Int) -> some View {
        if let m = metrics {
            VStack(alignment: .leading, spacing: 3) {
                if basePrice > 0 {
                    HStack(spacing: 5) {
                        Text("기준가: \(Self.formatCurrency(basePrice))원")
                            .scaledFont(size: 11, weight: .medium, design: .monospaced, scale: fontScale)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        
                        Spacer(minLength: 0)
                    }
                }
                
                HStack(spacing: 5) {
                    Text("현재가: \(Self.formatCurrency(m.currentPrice))원")
                        .scaledFont(size: 12, weight: .bold, design: .monospaced, scale: fontScale)
                        .lineLimit(1)
                    
                    if basePrice > 0 {
                        let diffAmount = m.currentPrice - basePrice
                        let diffRate = (Double(diffAmount) / Double(basePrice)) * 100.0
                        let sign = diffAmount > 0 ? "+" : ""
                        let diffColor: Color = diffAmount > 0 ? .red : (diffAmount < 0 ? .blue : .secondary)
                        
                        Text(String(format: "(%@%@원, %@%.2f%%)", sign, Self.formatCurrency(diffAmount), sign, diffRate))
                            .scaledFont(size: 11, weight: .semibold, design: .monospaced, scale: fontScale)
                            .foregroundColor(diffColor)
                            .lineLimit(1)
                    }
                    
                    Spacer(minLength: 0)
                }
                
                HStack(spacing: 5) {
                    Text(String(format: "VWAP: %@원 (%+.2f%%)", Self.formatCurrency(m.vwapPrice), m.vwapDeviationPercent))
                        .scaledFont(size: 11, weight: .semibold, design: .monospaced, scale: fontScale)
                        .foregroundColor(m.vwapDeviationPercent >= 0 ? .red : .blue)
                        .lineLimit(1)
                    
                    Spacer(minLength: 0)
                }
            }
        } else {
            Text("시세 수신 대기")
                .scaledFont(size: 11, scale: fontScale)
                .foregroundColor(.secondary)
        }
    }
    
    private func cardMovingAverageRow(metrics: SymbolLiveMetrics?) -> some View {
        let tfTag = viewModel.selectedMATimeframe.rawValue
        return VStack(alignment: .leading, spacing: 4) {
            Text("이평선 상승 각도 (\(tfTag) 기준)")
                .scaledFont(size: 10, weight: .semibold, scale: fontScale)
                .foregroundColor(.secondary)
            
            HStack(spacing: 8) {
                anglePill(label: "3이평 (MA3)", angle: metrics?.angleMA3, isActive: viewModel.useMA3Angle, threshold: viewModel.minAngleMA3)
                anglePill(label: "5이평 (MA5)", angle: metrics?.angleMA5, isActive: viewModel.useMA5Angle, threshold: viewModel.minAngleMA5)
                anglePill(label: "20이평 (MA20)", angle: metrics?.angleMA20, isActive: viewModel.useMA20Angle, threshold: viewModel.minAngleMA20)
            }
        }
    }
    private func cardFilterMetricsRow(metrics: SymbolLiveMetrics?) -> some View {
        HStack(spacing: 12) {
            metricItem(
                title: "호가잔량비",
                valueText: metrics.map { String(format: "%.2f배", $0.bidAskRatio) } ?? "-",
                isPassed: (metrics?.bidAskRatio ?? 0) >= viewModel.minBidAskRatio
            )
            metricItem(
                title: "체결강도",
                valueText: metrics.map { String(format: "%.0f%%", $0.buyPressure * 100) } ?? "-",
                isPassed: (metrics?.buyPressure ?? 0) >= viewModel.minBuyPressure
            )
            metricItem(
                title: "가격방어",
                valueText: metrics.map { String(format: "%.0f%%", $0.defenseRatio * 100) } ?? "-",
                isPassed: (metrics?.defenseRatio ?? 0) >= viewModel.minDefenseScore
            )
            metricItem(
                title: "허수취소",
                valueText: metrics.map { String(format: "%.0f%%", $0.cancellationRate * 100) } ?? "-",
                isPassed: metrics != nil && (metrics?.cancellationRate ?? 1.0) <= viewModel.maxBidCancellationRate
            )
        }
    }
    
    private func resolveBasePrice(for symbol: String) -> Int {
        if let firstBar = coordinator.liveCandlesMap[symbol]?[.min1]?.first, firstBar.open > 0 {
            if let meta = nameResolver.metadata(for: symbol), meta.lastPrice > 0 {
                let ratio = Double(firstBar.open) / Double(meta.lastPrice)
                if ratio < 0.70 || ratio > 1.30 {
                    return firstBar.open
                }
                return meta.lastPrice
            }
            return firstBar.open
        }
        if let meta = nameResolver.metadata(for: symbol), meta.lastPrice > 0 {
            return meta.lastPrice
        }
        return 0
    }
    
    private func sentimentGaugeView(score: Int, regime: MarketSentimentRegime) -> some View {
        let color = sentimentColor(for: regime)
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("매매심리")
                    .scaledFont(size: 10, scale: fontScale)
                    .foregroundColor(.secondary)
                Spacer()
                Text("\(regime.rawValue) (\(score)점)")
                    .scaledFont(size: 10, weight: .bold, design: .monospaced, scale: fontScale)
                    .foregroundColor(color)
            }
            
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.secondary.opacity(0.16))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(color)
                        .frame(width: geo.size.width * CGFloat(min(100, max(0, score))) / 100.0)
                }
            }
            .frame(height: 5)
        }
        .padding(.vertical, 2)
    }
    
    private func sentimentColor(for regime: MarketSentimentRegime) -> Color {
        switch regime {
        case .panicSell: return .blue
        case .bearishCaution: return .cyan
        case .neutral: return .secondary
        case .bullishConviction: return .green
        case .extremeFOMO: return .red
        }
    }
    
    private func anglePill(label: String, angle: Double?, isActive: Bool, threshold: Double) -> some View {
        let passed = isActive && (angle ?? -999) >= threshold
        let textColor: Color = !isActive ? .secondary : (passed ? .red : .primary)
        let bgColor: Color = !isActive ? Color.secondary.opacity(0.08) : (passed ? Color.red.opacity(0.14) : Color.secondary.opacity(0.12))
        
        return VStack(spacing: 2) {
            Text(label)
                .scaledFont(size: 10, scale: fontScale)
                .foregroundColor(.secondary)
            Text(angle.map { String(format: "%.0f°", $0) } ?? "-")
                .scaledFont(size: 11, weight: .bold, design: .monospaced, scale: fontScale)
                .foregroundColor(textColor)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 5).fill(bgColor))
    }
    
    private func metricItem(title: String, valueText: String, isPassed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .scaledFont(size: 10, scale: fontScale)
                .foregroundColor(.secondary)
            Text(valueText)
                .scaledFont(size: 11, weight: .bold, design: .monospaced, scale: fontScale)
                .foregroundColor(isPassed ? .green : .primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    
    static func formatCurrency(_ amount: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: amount)) ?? "\(amount)"
    }
}

/// 실시간 10단계 호가창(좌상단 매도잔량 · 중앙 호가 및 호가단위 등락률 · 좌하단 실시간 체결 · 우하단 매수잔량) 전용 서브뷰
private struct OrderBook10LevelView: View {
    let metrics: SymbolLiveMetrics
    let basePrice: Int
    let fontScale: CGFloat
    
    var body: some View {
        let asks = Array(metrics.askLevels.suffix(10))
        let bids = Array(metrics.bidLevels.prefix(10))
        let trades = Array(metrics.recentTrades.prefix(10))
        let maxVol = computeMaxVolume(asks: asks, bids: bids)
        
        VStack(spacing: 2) {
            HStack {
                Text("매도잔량")
                    .foregroundColor(.blue)
                Spacer()
                Text("10호가 · 등락률")
                    .foregroundColor(.secondary)
                Spacer()
                Text("매수잔량")
                    .foregroundColor(.red)
            }
            .scaledFont(size: 9, weight: .bold, scale: fontScale)
            .padding(.bottom, 2)
            
            ForEach(asks) { level in
                askRowView(level: level, maxVol: maxVol)
            }
            
            Divider()
                .padding(.vertical, 1)
            
            ForEach(Array(bids.enumerated()), id: \.element.id) { idx, level in
                let tradeRecord = idx < trades.count ? trades[idx] : nil
                bidWithBottomLeftTradeRow(level: level, maxVol: maxVol, trade: tradeRecord)
            }
            
            HStack {
                Text("총매도 \(LiveSymbolMetricsPanelView.formatCurrency(metrics.totalAskVolume))")
                    .foregroundColor(.blue)
                Spacer()
                Text(String(format: "잔량비 %.2f배", metrics.bidAskRatio))
                    .foregroundColor(metrics.bidAskRatio >= 1.0 ? .red : .blue)
                Spacer()
                Text("총매수 \(LiveSymbolMetricsPanelView.formatCurrency(metrics.totalBidVolume))")
                    .foregroundColor(.red)
            }
            .scaledFont(size: 9, weight: .bold, design: .monospaced, scale: fontScale)
            .padding(.top, 3)
        }
        .padding(7)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .windowBackgroundColor).opacity(0.65)))
    }
    
    private func computeMaxVolume(asks: [OrderBookLevel], bids: [OrderBookLevel]) -> Int {
        var peak = 1
        for item in asks where item.volume > peak { peak = item.volume }
        for item in bids where item.volume > peak { peak = item.volume }
        return peak
    }
    
    private func priceColor(for price: Int, fallback: Color) -> Color {
        guard basePrice > 0 else { return fallback }
        if price > basePrice { return .red }
        if price < basePrice { return .blue }
        return .primary
    }
    
    private func formattedTickChangeRate(for price: Int) -> String {
        guard basePrice > 0 else { return "0.00%" }
        let rate = (Double(price - basePrice) / Double(basePrice)) * 100.0
        if abs(rate) < 0.005 { return "0.00%" }
        return String(format: "%+.2f%%", rate)
    }
    
    private func centerPriceAndRateCell(price: Int, fallbackColor: Color) -> some View {
        let pColor = priceColor(for: price, fallback: fallbackColor)
        let isCurrent = price == metrics.currentPrice
        
        return HStack(spacing: 3) {
            Text(LiveSymbolMetricsPanelView.formatCurrency(price))
                .scaledFont(size: 10, weight: .bold, design: .monospaced, scale: fontScale)
                .foregroundColor(pColor)
                .lineLimit(1)
            
            Text(formattedTickChangeRate(for: price))
                .scaledFont(size: 8.5, weight: .medium, design: .monospaced, scale: fontScale)
                .foregroundColor(pColor.opacity(0.9))
                .lineLimit(1)
        }
        .padding(.horizontal, 4)
        .frame(width: 118, alignment: .center)
        .background(
            RoundedRectangle(cornerRadius: 3)
                .stroke(isCurrent ? Color.accentColor : Color.clear, lineWidth: 1)
        )
    }
    
    private func askRowView(level: OrderBookLevel, maxVol: Int) -> some View {
        let ratio = CGFloat(level.volume) / CGFloat(maxVol)
        
        return HStack(spacing: 4) {
            ZStack(alignment: .trailing) {
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.blue.opacity(0.18))
                        .frame(width: geo.size.width * ratio, alignment: .trailing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                Text(LiveSymbolMetricsPanelView.formatCurrency(level.volume))
                    .scaledFont(size: 9, design: .monospaced, scale: fontScale)
                    .foregroundColor(.blue)
                    .padding(.trailing, 4)
            }
            .frame(height: 15)
            
            centerPriceAndRateCell(price: level.price, fallbackColor: .blue)
            
            Spacer()
                .frame(maxWidth: .infinity)
        }
    }
    private func bidWithBottomLeftTradeRow(level: OrderBookLevel, maxVol: Int, trade: RecentTradeTickRecord?) -> some View {
        let ratio = CGFloat(level.volume) / CGFloat(maxVol)
        return HStack(spacing: 4) {
            HStack(spacing: 3) {
                if let t = trade {
                    let tickColor: Color = t.isBuyExecution ? .red : .blue
                    Text(LiveSymbolMetricsPanelView.formatCurrency(t.price))
                        .foregroundColor(tickColor)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text(LiveSymbolMetricsPanelView.formatCurrency(t.volume))
                        .fontWeight(.semibold)
                        .foregroundColor(tickColor)
                        .lineLimit(1)
                }
            }
            .scaledFont(size: 9, design: .monospaced, scale: fontScale)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 15)
            .background(Color.secondary.opacity(0.05))
            centerPriceAndRateCell(price: level.price, fallbackColor: .red)
            ZStack(alignment: .leading) {
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.red.opacity(0.18))
                        .frame(width: geo.size.width * ratio)
                }
                Text(LiveSymbolMetricsPanelView.formatCurrency(level.volume))
                    .scaledFont(size: 9, design: .monospaced, scale: fontScale)
                    .foregroundColor(.red)
                    .padding(.leading, 4)
            }
            .frame(height: 15)
        }
    }
}
