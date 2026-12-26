// ============================================================================
// 파일명: CandlestickChartView.swift
// 설명: 바스켓 감시 종목의 캔들스틱, 이동평균선(MA3·MA5·MA20), 장중 VWAP 기준선(하늘색) 및 하단 거래량 차트를 렌더링하는 뷰 모듈
// 변경이력:
// 1. 2026-12-25 22:20, 캔들스틱·이동평균선·VWAP·거래량 및 매수/매도 타점 차트 뷰 초기 구현
// 2. 2026-12-27 00:48, formatPrice 헬퍼 함수의 fallback 문자열 보간 오타("(price)" -> "\(price)") 수정
// ============================================================================

import SwiftUI

/// 바스켓 종목별 실시간 캔들스틱·이동평균선·VWAP·거래량 차트 뷰 구조체
struct CandlestickChartView: View {
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var coordinator: AutoTradingCoordinator
    @ObservedObject var nameResolver: StockNameResolver
    @ObservedObject var viewModel: TradingDashboardViewModel
    
    @State private var selectedSymbol: String = "005930"
    @State private var selectedTimeframe: CandleTimeframeOption = .min1
    
    var body: some View {
        let activeSymbol = resolveActiveSymbol()
        let bars = coordinator.liveCandlesMap[activeSymbol]?[selectedTimeframe] ?? []
        let symbolTrades = coordinator.executionRecords.filter { $0.symbol == activeSymbol }
        
        VStack(alignment: .leading, spacing: 10) {
            chartControlHeader(activeSymbol: activeSymbol, bars: bars)
            Divider()
            
            if bars.isEmpty {
                emptyChartPlaceholder(symbol: activeSymbol)
            } else {
                candlestickCanvas(bars: bars, trades: symbolTrades)
            }
        }
        .padding(16)
        .onAppear {
            if let first = viewModel.watchlist.first {
                selectedSymbol = first
            }
        }
    }
    
    /// 상단 종목 선택 버튼과 분봉 타임프레임 전환 바, 이평선·VWAP 범례 및 최신 가격 요약을 렌더링하는 헬퍼 메서드
    private func chartControlHeader(activeSymbol: String, bars: [IntradayCandleBar]) -> some View {
        HStack(spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(viewModel.watchlist, id: \.self) { symbol in
                        let isSelected = symbol == activeSymbol
                        Button {
                            selectedSymbol = symbol
                        } label: {
                            Text(nameResolver.displayName(for: symbol))
                                .scaledFont(size: 12, weight: isSelected ? .bold : .medium, scale: fontScale)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(isSelected ? Color.accentColor : Color(nsColor: .controlBackgroundColor))
                                )
                                .foregroundColor(isSelected ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            
            Picker("분봉 선택", selection: $selectedTimeframe) {
                ForEach(CandleTimeframeOption.allCases) { tf in
                    Text(tf.rawValue).tag(tf)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 220)
            
            HStack(spacing: 6) {
                Text("●MA3").foregroundColor(.green)
                Text("●MA5").foregroundColor(.orange)
                Text("●MA20").foregroundColor(.purple)
                Text("━VWAP").foregroundColor(.cyan)
            }
            .scaledFont(size: 10, weight: .bold, scale: fontScale)
            .fixedSize()
            
            if let lastBar = bars.last {
                let latestVWAP = MultiTimeframeTrendTracker.vwapSeries(bars: bars).last ?? nil
                HStack(spacing: 8) {
                    Text("종:\(formatPrice(lastBar.close))")
                        .fontWeight(.bold)
                    if let vwapVal = latestVWAP {
                        Text("VWAP:\(formatPrice(Int(vwapVal.rounded())))")
                            .foregroundColor(.cyan)
                    }
                }
                .scaledFont(size: 11, design: .monospaced, scale: fontScale)
                .fixedSize()
            }
        }
    }
    /// 벡터 Canvas로 상단 캔들스틱·이동평균선·VWAP 기준선·체결 마커와 하단 거래량 막대 그래프를 함께 그리는 헬퍼 메서드
    private func candlestickCanvas(bars: [IntradayCandleBar], trades: [TradeExecutionRecord]) -> some View {
        let minLow = bars.map { $0.low }.min() ?? 0
        let maxHigh = bars.map { $0.high }.max() ?? 1
        let priceSpan = max(1, maxHigh - minLow)
        let paddedMin = Double(minLow) - Double(priceSpan) * 0.08
        let paddedMax = Double(maxHigh) + Double(priceSpan) * 0.08
        let totalRange = max(1.0, paddedMax - paddedMin)
        let maxVolume = max(1, bars.map { $0.volume }.max() ?? 1)
        let intervalSec = timeframeSeconds(selectedTimeframe)
        
        let ma3Series = MultiTimeframeTrendTracker.movingAverageSeries(bars: bars, period: 3)
        let ma5Series = MultiTimeframeTrendTracker.movingAverageSeries(bars: bars, period: 5)
        let ma20Series = MultiTimeframeTrendTracker.movingAverageSeries(bars: bars, period: 20)
        let vwapSeries = MultiTimeframeTrendTracker.vwapSeries(bars: bars)
        
        return GeometryReader { geometry in
            let rightAxisWidth: CGFloat = 72 * fontScale
            let chartWidth = max(100, geometry.size.width - rightAxisWidth)
            let totalHeight = max(160, geometry.size.height - 16)
            let priceAreaHeight = totalHeight * 0.72
            let volumeTopY = totalHeight * 0.76
            let volumeAreaHeight = totalHeight * 0.24
            let slotWidth = chartWidth / CGFloat(max(bars.count, 12))
            let bodyWidth = max(4, min(22, slotWidth * 0.65))
            
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    // 1. 주가 영역 가로 눈금선 및 가격 라벨 렌더링
                    for step in 0...4 {
                        let ratio = CGFloat(step) / 4.0
                        let yPos = priceAreaHeight * ratio
                        var gridPath = Path()
                        gridPath.move(to: CGPoint(x: 0, y: yPos))
                        gridPath.addLine(to: CGPoint(x: chartWidth, y: yPos))
                        context.stroke(gridPath, with: .color(.secondary.opacity(0.18)), lineWidth: 1)
                        
                        let priceAtGrid = Int(paddedMax - (totalRange * Double(ratio)))
                        let labelText = Text(formatPrice(priceAtGrid))
                            .font(.system(size: 10 * fontScale, design: .monospaced))
                            .foregroundColor(.secondary)
                        context.draw(labelText, at: CGPoint(x: chartWidth + 6, y: yPos), anchor: .leading)
                    }
                    
                    // 2. 주가 영역과 거래량 영역 구분선 및 최대 거래량 눈금 라벨
                    var sepLine = Path()
                    sepLine.move(to: CGPoint(x: 0, y: volumeTopY - 4))
                    sepLine.addLine(to: CGPoint(x: chartWidth + rightAxisWidth - 8, y: volumeTopY - 4))
                    context.stroke(sepLine, with: .color(.secondary.opacity(0.28)), lineWidth: 1)
                    
                    let maxVolLabel = Text("거래 \(formatCompactVolume(maxVolume))")
                        .font(.system(size: 9 * fontScale, design: .monospaced))
                        .foregroundColor(.secondary)
                    context.draw(maxVolLabel, at: CGPoint(x: chartWidth + 6, y: volumeTopY + 4), anchor: .leading)
                    
                    // 3. 캔들스틱, 체결 마커 및 하단 거래량 막대 렌더링
                    for (index, bar) in bars.enumerated() {
                        let centerX = (CGFloat(index) + 0.5) * slotWidth
                        let yHigh = priceAreaHeight * CGFloat((paddedMax - Double(bar.high)) / totalRange)
                        let yLow = priceAreaHeight * CGFloat((paddedMax - Double(bar.low)) / totalRange)
                        let yOpen = priceAreaHeight * CGFloat((paddedMax - Double(bar.open)) / totalRange)
                        let yClose = priceAreaHeight * CGFloat((paddedMax - Double(bar.close)) / totalRange)
                        
                        let isBullish = bar.close >= bar.open
                        let candleColor: Color = isBullish ? .red : .blue
                        
                        var wickPath = Path()
                        wickPath.move(to: CGPoint(x: centerX, y: yHigh))
                        wickPath.addLine(to: CGPoint(x: centerX, y: yLow))
                        context.stroke(wickPath, with: .color(candleColor), lineWidth: 1.4)
                        
                        let bodyTop = min(yOpen, yClose)
                        let bodyHeight = max(2.0, abs(yClose - yOpen))
                        let bodyRect = CGRect(
                            x: centerX - (bodyWidth / 2.0),
                            y: bodyTop,
                            width: bodyWidth,
                            height: bodyHeight
                        )
                        context.fill(Path(bodyRect), with: .color(candleColor))
                        
                        // 하단 거래량 막대 그래프
                        let volRatio = CGFloat(bar.volume) / CGFloat(maxVolume)
                        let barHeight = max(2.0, volumeAreaHeight * volRatio)
                        let volRect = CGRect(
                            x: centerX - (bodyWidth / 2.0),
                            y: volumeTopY + (volumeAreaHeight - barHeight),
                            width: bodyWidth,
                            height: barHeight
                        )
                        context.fill(Path(volRect), with: .color(candleColor.opacity(0.72)))
                        
                        // 해당 캔들 시간 구간 내 체결된 매수(▲) / 매도(▼) 타점 표시
                        let matchingTrades = trades.filter {
                            let tEpoch = Int($0.timestamp.timeIntervalSince1970)
                            return (tEpoch / intervalSec) * intervalSec == bar.bucketStartEpoch
                        }
                        for trade in matchingTrades {
                            let isBuy = trade.side == .buy
                            let markerY = isBuy ? min(priceAreaHeight - 6, yLow + 10) : max(6, yHigh - 10)
                            let markerText = Text(isBuy ? "▲매수" : "▼매도")
                                .font(.system(size: 9 * fontScale, weight: .bold))
                                .foregroundColor(isBuy ? .red : .blue)
                            context.draw(markerText, at: CGPoint(x: centerX, y: markerY), anchor: .center)
                        }
                    }
                    
                    // 4. 이동평균선(MA3 초록, MA5 주황, MA20 보라) 및 장중 VWAP(하늘색) 기준선 렌더링
                    drawTrendLine(context: &context, series: ma3Series, color: .green, lineWidth: 1.5, slotWidth: slotWidth, chartHeight: priceAreaHeight, paddedMax: paddedMax, totalRange: totalRange)
                    drawTrendLine(context: &context, series: ma5Series, color: .orange, lineWidth: 1.5, slotWidth: slotWidth, chartHeight: priceAreaHeight, paddedMax: paddedMax, totalRange: totalRange)
                    drawTrendLine(context: &context, series: ma20Series, color: .purple, lineWidth: 1.5, slotWidth: slotWidth, chartHeight: priceAreaHeight, paddedMax: paddedMax, totalRange: totalRange)
                    drawTrendLine(context: &context, series: vwapSeries, color: .cyan, lineWidth: 2.2, slotWidth: slotWidth, chartHeight: priceAreaHeight, paddedMax: paddedMax, totalRange: totalRange)
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25), lineWidth: 1))
    }
    
    /// 이동평균선 및 VWAP 시계열을 부드러운 꺾은선으로 렌더링하는 헬퍼 메서드
    private func drawTrendLine(
        context: inout GraphicsContext,
        series: [Double?],
        color: Color,
        lineWidth: CGFloat,
        slotWidth: CGFloat,
        chartHeight: CGFloat,
        paddedMax: Double,
        totalRange: Double
    ) {
        var path = Path()
        var started = false
        for (idx, value) in series.enumerated() {
            guard let val = value else { continue }
            let x = (CGFloat(idx) + 0.5) * slotWidth
            let y = chartHeight * CGFloat((paddedMax - val) / totalRange)
            if !started {
                path.move(to: CGPoint(x: x, y: y))
                started = true
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        if started {
            context.stroke(path, with: .color(color), lineWidth: lineWidth)
        }
    }
    
    private func emptyChartPlaceholder(symbol: String) -> some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "chart.bar.xaxis")
                .scaledFont(size: 28, scale: fontScale)
                .foregroundColor(.secondary)
            Text("[\(nameResolver.formattedTitle(for: symbol))] \(selectedTimeframe.rawValue) 캔들 데이터를 기다리는 중입니다.")
                .scaledFont(size: 12, scale: fontScale)
                .foregroundColor(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
    }
    
    private func resolveActiveSymbol() -> String {
        if viewModel.watchlist.contains(selectedSymbol) {
            return selectedSymbol
        }
        return viewModel.watchlist.first ?? selectedSymbol
    }
    
    private func timeframeSeconds(_ option: CandleTimeframeOption) -> Int {
        switch option {
        case .min1: return 60
        case .min3: return 180
        case .min5: return 300
        case .min20: return 1200
        }
    }
    
    private func formatPrice(_ price: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: price)) ?? "(price)"
    }
    private func formatCompactVolume(_ volume: Int) -> String {
        if volume >= 10_000 {
            return String(format: "%.1f만", Double(volume) / 10_000.0)
        }
        return formatPrice(volume)
    }
}
