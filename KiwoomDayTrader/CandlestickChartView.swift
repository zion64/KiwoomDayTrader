// [블럭 1/5]
// ============================================================================
// 파일명: CandlestickChartView.swift
// 설명: 로컬 번들 내장 TradingView Lightweight Charts(WKWebView) 기반 캔들스틱·이동평균선·VWAP·거래량·체결 마커 및 기준가 대비 등락률 차트 모듈
// 변경이력:
// 1. 2026-12-25 22:20, 캔들스틱·이동평균선·VWAP·거래량 및 매수/매도 타점 차트 뷰 초기 구현
// 2. 2026-12-27 00:48, formatPrice 헬퍼 함수의 fallback 문자열 보간 오타 수정
// 3. 2026-12-27 18:52, 로컬 번들 내장 TradingView Lightweight Charts(WKWebView) 기반 줌·팬·크로스헤어·보유평균단가 라인·체결 마커 차트로 업그레이드
// 4. 2026-12-27 19:15, WKWebView 오토리사이징·프레임 크기 고정 및 jsDelivr 정식 패키지 경로(@4.2.0/dist) 적용
// 5. 2026-12-27 19:35, 좌측 상단 오버레이 이동평균선(MA3·MA5·MA20)·VWAP 실시간 컬러 범례 및 매수·매도 체결 마커 캔들 스냅 표시 통합
// 6. 2026-12-27 19:54, 실시간 캔들 차트 기본 타임프레임을 3분봉(.min3)으로 변경
// 7. 2026-12-27 20:16, 시뮬레이션 및 실전·모의 모두 정확한 캔들 봉 위치에 마커가 찍히도록 chartCandleTimestamp 우선 매칭 적용
// 8. 2026-12-27 20:30, 상단 헤더·HUD 오버레이·우측 가격축 및 기준가(0.00%) 수평 점선에 기준가 대비 등락률(%) 표시 추가
// ============================================================================

import SwiftUI
import WebKit

/// TradingView Lightweight Charts에 전달할 직렬화 데이터 페이로드
private struct ChartBridgePayload: Encodable {
    struct CandleItem: Encodable {
        let time: Int
        let open: Double
        let high: Double
        let low: Double
        let close: Double
    }
    
    struct LineItem: Encodable {
        let time: Int
        let value: Double
    }
    
    struct VolumeItem: Encodable {
        let time: Int
        let value: Double
        let color: String
    }
    
    struct MarkerItem: Encodable {
        let time: Int
        let position: String
        let color: String
        let shape: String
        let text: String
    }
    
    let symbolTitle: String
    let timeframeLabel: String
    let isDark: Bool
    let basePrice: Double
    let candles: [CandleItem]
    let ma3: [LineItem]
    let ma5: [LineItem]
    let ma20: [LineItem]
    let vwap: [LineItem]
    let volumes: [VolumeItem]
    let markers: [MarkerItem]
    let avgBuyPrice: Double?
    let resetZoom: Bool
}

/// 바스켓 종목별 실시간 TradingView Lightweight Charts 뷰 구조체
struct CandlestickChartView: View {
    @Environment(\.appFontScale) private var fontScale
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: AutoTradingCoordinator
    @ObservedObject var nameResolver: StockNameResolver
    @ObservedObject var viewModel: TradingDashboardViewModel
    
    @State private var selectedSymbol: String = "005930"
    @State private var selectedTimeframe: CandleTimeframeOption = .min3
    @State private var zoomResetToken: UUID = UUID()
    
    var body: some View {
        let activeSymbol = resolveActiveSymbol()
        let bars = coordinator.liveCandlesMap[activeSymbol]?[selectedTimeframe] ?? []
        let symbolTrades = coordinator.executionRecords.filter { $0.symbol == activeSymbol }
        let holding = coordinator.accountSummary.holdings.first { $0.symbol == activeSymbol && $0.quantity > 0 }
        let basePrice = resolveBasePrice(for: activeSymbol, bars: bars)
        
        VStack(alignment: .leading, spacing: 10) {
            chartControlHeader(activeSymbol: activeSymbol, bars: bars, basePrice: basePrice)
            Divider()
            
            if bars.isEmpty {
                emptyChartPlaceholder(symbol: activeSymbol)
            } else {
                let payload = buildChartPayload(
                    symbol: activeSymbol,
                    basePrice: basePrice,
                    bars: bars,
                    trades: symbolTrades,
                    avgBuyPrice: holding?.averageBuyPrice
                )
                TradingViewLightweightWebView(
                    payload: payload,
                    zoomResetToken: zoomResetToken
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                )
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if let first = viewModel.watchlist.first {
                selectedSymbol = first
            }
        }
    }
    // [블럭 2/5]
        /// 상단 종목 선택 바, 분봉 전환, 범례, 기준가 대비 등락률 및 차트 배율 초기화 버튼 헤더
        private func chartControlHeader(activeSymbol: String, bars: [IntradayCandleBar], basePrice: Int) -> some View {
            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(viewModel.watchlist, id: \.self) { symbol in
                            let isSelected = symbol == activeSymbol
                            Button {
                                selectedSymbol = symbol
                                zoomResetToken = UUID()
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
                .frame(width: 215)
                .onChange(of: selectedTimeframe) { _, _ in
                    zoomResetToken = UUID()
                }
                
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
                    let diff = basePrice > 0 ? (lastBar.close - basePrice) : 0
                    let diffPct = basePrice > 0 ? (Double(diff) / Double(basePrice)) * 100.0 : 0.0
                    let diffColor: Color = diff > 0 ? .red : (diff < 0 ? .blue : .primary)
                    
                    HStack(spacing: 8) {
                        if basePrice > 0 {
                            Text("기준:\(formatPrice(basePrice))")
                                .foregroundColor(.secondary)
                        }
                        Text("현재:\(formatPrice(lastBar.close))")
                            .fontWeight(.bold)
                            .foregroundColor(diffColor)
                        if basePrice > 0 {
                            Text(String(format: "(%@%@, %+.2f%%)", diff > 0 ? "+" : "", formatPrice(diff), diffPct))
                                .fontWeight(.bold)
                                .foregroundColor(diffColor)
                        }
                        if let vwapVal = latestVWAP {
                            Text("VWAP:\(formatPrice(Int(vwapVal.rounded())))")
                                .foregroundColor(.cyan)
                        }
                    }
                    .scaledFont(size: 11, design: .monospaced, scale: fontScale)
                    .fixedSize()
                }
                
                Button {
                    zoomResetToken = UUID()
                } label: {
                    Label("배율 초기화", systemImage: "arrow.up.left.and.arrow.down.right")
                        .scaledFont(size: 10.5, weight: .semibold, scale: fontScale)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .help("마우스 휠 줌 및 드래그 이동 위치를 전체 보기로 초기화")
            }
        }
        
        /// 캔들·이평선·VWAP·거래량·체결 마커 및 기준가를 TradingView Lightweight Charts 규격 페이로드로 변환하는 메서드
        private func buildChartPayload(
            symbol: String,
            basePrice: Int,
            bars: [IntradayCandleBar],
            trades: [TradeExecutionRecord],
            avgBuyPrice: Int?
        ) -> ChartBridgePayload {
            // KST(+09:00) 시각이 차트 X축에 그대로 표시되도록 9시간(32,400초) 오프셋 보정
            let kstOffset = 9 * 3600
            let sortedBars = bars.sorted { $0.bucketStartEpoch < $1.bucketStartEpoch }
            
            let ma3Series = MultiTimeframeTrendTracker.movingAverageSeries(bars: sortedBars, period: 3)
            let ma5Series = MultiTimeframeTrendTracker.movingAverageSeries(bars: sortedBars, period: 5)
            let ma20Series = MultiTimeframeTrendTracker.movingAverageSeries(bars: sortedBars, period: 20)
            let vwapSeries = MultiTimeframeTrendTracker.vwapSeries(bars: sortedBars)
            
            var candleItems: [ChartBridgePayload.CandleItem] = []
            var ma3Items: [ChartBridgePayload.LineItem] = []
            var ma5Items: [ChartBridgePayload.LineItem] = []
            var ma20Items: [ChartBridgePayload.LineItem] = []
            var vwapItems: [ChartBridgePayload.LineItem] = []
            var volumeItems: [ChartBridgePayload.VolumeItem] = []
            
            for (idx, bar) in sortedBars.enumerated() {
                let chartTime = bar.bucketStartEpoch + kstOffset
                candleItems.append(
                    ChartBridgePayload.CandleItem(
                        time: chartTime,
                        open: Double(bar.open),
                        high: Double(bar.high),
                        low: Double(bar.low),
                        close: Double(bar.close)
                    )
                )
                
                let isBullish = bar.close >= bar.open
                volumeItems.append(
                    ChartBridgePayload.VolumeItem(
                        time: chartTime,
                        value: Double(bar.volume),
                        color: isBullish ? "rgba(239, 68, 68, 0.45)" : "rgba(59, 130, 246, 0.45)"
                    )
                )
                
                if let v3 = ma3Series[idx] {
                    ma3Items.append(ChartBridgePayload.LineItem(time: chartTime, value: v3))
                }
                if let v5 = ma5Series[idx] {
                    ma5Items.append(ChartBridgePayload.LineItem(time: chartTime, value: v5))
                }
                if let v20 = ma20Series[idx] {
                    ma20Items.append(ChartBridgePayload.LineItem(time: chartTime, value: v20))
                }
                if let vw = vwapSeries[idx] {
                    vwapItems.append(ChartBridgePayload.LineItem(time: chartTime, value: vw))
                }
            }
            
            let intervalSec = timeframeSeconds(selectedTimeframe)
            let barTimes = sortedBars.map { $0.bucketStartEpoch + kstOffset }
            let validTimes = Set(barTimes)
            var markerItems: [ChartBridgePayload.MarkerItem] = []
            
            let sortedTrades = trades.sorted {
                ($0.chartCandleTimestamp ?? $0.timestamp) < ($1.chartCandleTimestamp ?? $1.timestamp)
            }
            
            for trade in sortedTrades {
                guard !barTimes.isEmpty else { break }
                let effectiveDate = trade.chartCandleTimestamp ?? trade.timestamp
                let tEpoch = Int(effectiveDate.timeIntervalSince1970)
                let rawBucket = ((tEpoch / intervalSec) * intervalSec) + kstOffset
                
                let matchedTime: Int
                if validTimes.contains(rawBucket) {
                    matchedTime = rawBucket
                } else if let nearest = barTimes.min(by: { abs($0 - rawBucket) < abs($1 - rawBucket) }) {
                    matchedTime = nearest
                } else {
                    continue
                }
                
                let isBuy = trade.side == .buy
                let labelText: String
                if isBuy {
                    labelText = "매수 \(formatPrice(trade.price)) (\(trade.quantity)주)"
                } else if let rate = trade.realizedReturnRate {
                    labelText = String(format: "매도 %@ (%+.2f%%)", formatPrice(trade.price), rate)
                } else {
                    labelText = "매도 \(formatPrice(trade.price)) (\(trade.quantity)주)"
                }
                
                markerItems.append(
                    ChartBridgePayload.MarkerItem(
                        time: matchedTime,
                        position: isBuy ? "belowBar" : "aboveBar",
                        color: isBuy ? "#ef4444" : "#3b82f6",
                        shape: isBuy ? "arrowUp" : "arrowDown",
                        text: labelText
                    )
                )
            }
            
            return ChartBridgePayload(
                symbolTitle: nameResolver.formattedTitle(for: symbol),
                timeframeLabel: selectedTimeframe.rawValue,
                isDark: colorScheme == .dark,
                basePrice: Double(basePrice),
                candles: candleItems,
                ma3: ma3Items,
                ma5: ma5Items,
                ma20: ma20Items,
                vwap: vwapItems,
                volumes: volumeItems,
                markers: markerItems,
                avgBuyPrice: avgBuyPrice.map { Double($0) },
                resetZoom: false
            )
        }
    // [블럭 3/5]
        /// 로컬 DB 전일종가(lastPrice) 또는 장초반 시가 기준으로 기준가를 산출하는 헬퍼 메서드
        private func resolveBasePrice(for symbol: String, bars: [IntradayCandleBar]) -> Int {
            let oneMinFirst = coordinator.liveCandlesMap[symbol]?[.min1]?.first?.open ?? bars.first?.open ?? 0
            if oneMinFirst > 0 {
                if let meta = nameResolver.metadata(for: symbol), meta.lastPrice > 0 {
                    let ratio = Double(oneMinFirst) / Double(meta.lastPrice)
                    if ratio < 0.70 || ratio > 1.30 {
                        return oneMinFirst
                    }
                    return meta.lastPrice
                }
                return oneMinFirst
            }
            if let meta = nameResolver.metadata(for: symbol), meta.lastPrice > 0 {
                return meta.lastPrice
            }
            return 0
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
            return formatter.string(from: NSNumber(value: price)) ?? "\(price)"
        }
    }

    /// 로컬 번들 내장 lightweight-charts.standalone.production.js를 로드해 렌더링하는 WKWebView 래퍼
    private struct TradingViewLightweightWebView: NSViewRepresentable {
        let payload: ChartBridgePayload
        let zoomResetToken: UUID
        
        func makeCoordinator() -> Coordinator {
            Coordinator()
        }
        
        func makeNSView(context: Context) -> WKWebView {
            let config = WKWebViewConfiguration()
            config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
            
            let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 420), configuration: config)
            webView.autoresizingMask = [.width, .height]
            webView.setValue(false, forKey: "drawsBackground")
            webView.navigationDelegate = context.coordinator
            
            context.coordinator.latestPayload = payload
            context.coordinator.lastResetToken = zoomResetToken
            
            let html = Self.buildEmbeddedHTML()
            let baseURL = Bundle.main.resourceURL
            webView.loadHTMLString(html, baseURL: baseURL)
            return webView
        }
        
        func updateNSView(_ webView: WKWebView, context: Context) {
            let shouldReset = (context.coordinator.lastResetToken != zoomResetToken)
            context.coordinator.lastResetToken = zoomResetToken
            
            let adjustedPayload = ChartBridgePayload(
                symbolTitle: payload.symbolTitle,
                timeframeLabel: payload.timeframeLabel,
                isDark: payload.isDark,
                basePrice: payload.basePrice,
                candles: payload.candles,
                ma3: payload.ma3,
                ma5: payload.ma5,
                ma20: payload.ma20,
                vwap: payload.vwap,
                volumes: payload.volumes,
                markers: payload.markers,
                avgBuyPrice: payload.avgBuyPrice,
                resetZoom: shouldReset
            )
            context.coordinator.latestPayload = adjustedPayload
            context.coordinator.pushPayloadIfReady(to: webView)
        }
        
        final class Coordinator: NSObject, WKNavigationDelegate {
            var isPageLoaded: Bool = false
            var latestPayload: ChartBridgePayload?
            var lastResetToken: UUID = UUID()
            
            func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
                isPageLoaded = true
                pushPayloadIfReady(to: webView)
            }
            
            func pushPayloadIfReady(to webView: WKWebView) {
                guard isPageLoaded, let payload = latestPayload else { return }
                let encoder = JSONEncoder()
                guard let data = try? encoder.encode(payload),
                      let jsonString = String(data: data, encoding: .utf8) else {
                    return
                }
                let js = "if (window.renderKiwoomChart) { window.renderKiwoomChart(\(jsonString)); }"
                webView.evaluateJavaScript(js, completionHandler: nil)
            }
        }
        // [블럭 4/5]
            /// 앱 번들 내 lightweight-charts.standalone.production.js를 우선 참조하고 기준가 대비 등락률(%)을 표시하는 HTML 템플릿 생성 메서드
            private static func buildEmbeddedHTML() -> String {
                let scriptTag: String
                if let localURL = Bundle.main.url(forResource: "lightweight-charts.standalone.production", withExtension: "js"),
                   let jsContent = try? String(contentsOf: localURL, encoding: .utf8),
                   jsContent.count > 10_000,
                   !jsContent.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") {
                    scriptTag = "<script src=\"lightweight-charts.standalone.production.js\"></script>"
                } else {
                    let cdnHost = "cdn.jsdelivr.net"
                    let cdnPath = "npm/lightweight-charts@4.2.0/dist/lightweight-charts.standalone.production.js"
                    scriptTag = "<script src=\"https://\(cdnHost)/\(cdnPath)\"></script>"
                }
                
                return """
                <!DOCTYPE html>
                <html lang="ko">
                <head>
                <meta charset="UTF-8" />
                <meta name="viewport" content="width=device-width, initial-scale=1.0" />
                \(scriptTag)
                <style>
                  * { box-sizing: border-box; margin: 0; padding: 0; }
                  html, body, #chart-container {
                    width: 100%;
                    height: 100%;
                    overflow: hidden;
                    background: transparent;
                    font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", monospace;
                  }
                  #hud-overlay {
                    position: absolute;
                    top: 8px;
                    left: 12px;
                    z-index: 10;
                    font-size: 11px;
                    line-height: 1.55;
                    pointer-events: none;
                    padding: 5px 10px;
                    border-radius: 6px;
                    background: rgba(128, 128, 128, 0.14);
                    backdrop-filter: blur(4px);
                  }
                  .legend-row {
                    display: flex;
                    flex-wrap: wrap;
                    gap: 10px;
                    margin-top: 2px;
                    font-size: 10.5px;
                  }
                  .legend-item {
                    display: inline-flex;
                    align-items: center;
                    gap: 4px;
                    font-weight: 600;
                  }
                  .dot {
                    width: 7px;
                    height: 7px;
                    border-radius: 50%;
                    display: inline-block;
                  }
                </style>
                </head>
                <body>
                <div id="hud-overlay">차트 초기화 중...</div>
                <div id="chart-container"></div>
                <script>
                  let chart = null;
                  let candleSeries = null;
                  let ma3Series = null;
                  let ma5Series = null;
                  let ma20Series = null;
                  let vwapSeries = null;
                  let volumeSeries = null;
                  let basePriceLine = null;
                  let avgBuyPriceLine = null;
                  let hasInitializedFit = false;
                  let lastSymbolKey = "";
                  let currentBasePrice = 0;
                  let latestSnapshot = { bar: null, vol: null, ma3: null, ma5: null, ma20: null, vwap: null };

                  function fmtNum(n) {
                    if (n === null || n === undefined || isNaN(n)) return "-";
                    return Math.round(n).toLocaleString("ko-KR");
                  }

                  function fmtRateStr(price) {
                    if (!currentBasePrice || currentBasePrice <= 0 || price === null || price === undefined || isNaN(price)) {
                      return "";
                    }
                    const pct = ((price - currentBasePrice) / currentBasePrice) * 100.0;
                    const sign = pct > 0.004 ? "+" : "";
                    return ` (${sign}${pct.toFixed(2)}%)`;
                  }

                  function fmtPriceWithRate(price) {
                    return `${fmtNum(price)}${fmtRateStr(price)}`;
                  }

                  function rateSpan(price, fallbackColor) {
                    if (!currentBasePrice || currentBasePrice <= 0 || price === null || price === undefined || isNaN(price)) {
                      return `<b style="color:${fallbackColor || "inherit"}">${fmtNum(price)}</b>`;
                    }
                    const diff = price - currentBasePrice;
                    const pct = (diff / currentBasePrice) * 100.0;
                    const color = diff > 0 ? "#ef4444" : (diff < 0 ? "#3b82f6" : (fallbackColor || "inherit"));
                    const sign = pct > 0.004 ? "+" : "";
                    return `<b style="color:${color}">${fmtNum(price)} (${sign}${pct.toFixed(2)}%)</b>`;
                  }

                  function renderHudHTML(c, v, m3, m5, m20, vw) {
                    if (!c) return `<b>${lastSymbolKey}</b>`;
                    const basePart = currentBasePrice > 0 ? ` · 기준가:${fmtNum(currentBasePrice)}` : "";
                    const ohlcLine =
                      `<div><b>${lastSymbolKey}</b>${basePart} &nbsp; ` +
                      `시:${rateSpan(c.open)} · ` +
                      `고:${rateSpan(c.high, "#ef4444")} · ` +
                      `저:${rateSpan(c.low, "#3b82f6")} · ` +
                      `종:${rateSpan(c.close)}` +
                      (v !== null && v !== undefined ? ` · 거래량:<b>${fmtNum(v)}</b>` : "") +
                      `</div>`;

                    const legendLine =
                      `<div class="legend-row">` +
                      `<span class="legend-item" style="color:#22c55e"><span class="dot" style="background:#22c55e"></span>MA3: ${fmtNum(m3)}</span>` +
                      `<span class="legend-item" style="color:#f97316"><span class="dot" style="background:#f97316"></span>MA5: ${fmtNum(m5)}</span>` +
                      `<span class="legend-item" style="color:#a855f7"><span class="dot" style="background:#a855f7"></span>MA20: ${fmtNum(m20)}</span>` +
                      `<span class="legend-item" style="color:#06b6d4"><span class="dot" style="background:#06b6d4"></span>VWAP: ${fmtNum(vw)}</span>` +
                      `</div>`;

                    return ohlcLine + legendLine;
                  }
                  function initChartIfNeeded(isDark) {
                    if (chart) return;
                    const container = document.getElementById("chart-container");
                    const rect = container.getBoundingClientRect();
                    chart = LightweightCharts.createChart(container, {
                      width: Math.max(300, rect.width),
                      height: Math.max(220, rect.height),
                      autoSize: true,
                      layout: {
                        background: { type: "solid", color: isDark ? "#181a20" : "#ffffff" },
                        textColor: isDark ? "#d1d5db" : "#374151",
                        fontFamily: '-apple-system, BlinkMacSystemFont, "SF Mono", monospace',
                        fontSize: 11
                      },
                      grid: {
                        vertLines: { color: isDark ? "rgba(255,255,255,0.06)" : "rgba(0,0,0,0.06)" },
                        horzLines: { color: isDark ? "rgba(255,255,255,0.06)" : "rgba(0,0,0,0.06)" }
                      },
                      crosshair: {
                        mode: LightweightCharts.CrosshairMode.Normal
                      },
                      rightPriceScale: {
                        borderColor: isDark ? "rgba(255,255,255,0.16)" : "rgba(0,0,0,0.16)",
                        scaleMargins: { top: 0.14, bottom: 0.26 }
                      },
                      timeScale: {
                        borderColor: isDark ? "rgba(255,255,255,0.16)" : "rgba(0,0,0,0.16)",
                        timeVisible: true,
                        secondsVisible: false
                      },
                      localization: {
                        priceFormatter: (p) => fmtPriceWithRate(p)
                      }
                    });

                    candleSeries = chart.addCandlestickSeries({
                      upColor: "#ef4444",
                      downColor: "#3b82f6",
                      borderUpColor: "#ef4444",
                      borderDownColor: "#3b82f6",
                      wickUpColor: "#ef4444",
                      wickDownColor: "#3b82f6"
                    });

                    ma3Series = chart.addLineSeries({ color: "#22c55e", lineWidth: 1.5, priceLineVisible: false, lastValueVisible: false });
                    ma5Series = chart.addLineSeries({ color: "#f97316", lineWidth: 1.5, priceLineVisible: false, lastValueVisible: false });
                    ma20Series = chart.addLineSeries({ color: "#a855f7", lineWidth: 1.5, priceLineVisible: false, lastValueVisible: false });
                    vwapSeries = chart.addLineSeries({ color: "#06b6d4", lineWidth: 2.2, priceLineVisible: false, lastValueVisible: false });

                    volumeSeries = chart.addHistogramSeries({
                      priceFormat: { type: "volume" },
                      priceScaleId: ""
                    });
                    volumeSeries.priceScale().applyOptions({
                      scaleMargins: { top: 0.78, bottom: 0.0 }
                    });

                    chart.subscribeCrosshairMove((param) => {
                      const hud = document.getElementById("hud-overlay");
                      if (!param || !param.time || !param.seriesData) {
                        hud.innerHTML = renderHudHTML(
                          latestSnapshot.bar,
                          latestSnapshot.vol,
                          latestSnapshot.ma3,
                          latestSnapshot.ma5,
                          latestSnapshot.ma20,
                          latestSnapshot.vwap
                        );
                        return;
                      }
                      const c = param.seriesData.get(candleSeries);
                      const v = param.seriesData.get(volumeSeries);
                      const m3 = param.seriesData.get(ma3Series);
                      const m5 = param.seriesData.get(ma5Series);
                      const m20 = param.seriesData.get(ma20Series);
                      const vw = param.seriesData.get(vwapSeries);
                      if (c) {
                        hud.innerHTML = renderHudHTML(
                          c,
                          v ? v.value : null,
                          m3 ? m3.value : null,
                          m5 ? m5.value : null,
                          m20 ? m20.value : null,
                          vw ? vw.value : null
                        );
                      }
                    });
                  }

                  window.renderKiwoomChart = function(payload) {
                    if (typeof LightweightCharts === "undefined") {
                      document.getElementById("hud-overlay").innerText = "차트 JS 라이브러리를 불러오지 못했습니다.";
                      return;
                    }
                    currentBasePrice = payload.basePrice || 0;
                    initChartIfNeeded(payload.isDark);

                    chart.applyOptions({
                      layout: {
                        background: { type: "solid", color: payload.isDark ? "#181a20" : "#ffffff" },
                        textColor: payload.isDark ? "#d1d5db" : "#374151"
                      },
                      grid: {
                        vertLines: { color: payload.isDark ? "rgba(255,255,255,0.06)" : "rgba(0,0,0,0.06)" },
                        horzLines: { color: payload.isDark ? "rgba(255,255,255,0.06)" : "rgba(0,0,0,0.06)" }
                      },
                      localization: {
                        priceFormatter: (p) => fmtPriceWithRate(p)
                      }
                    });

                    const currentKey = `${payload.symbolTitle} (${payload.timeframeLabel})`;
                    const symbolChanged = (lastSymbolKey !== currentKey);
                    lastSymbolKey = currentKey;

                    const candles = payload.candles || [];
                    const ma3List = payload.ma3 || [];
                    const ma5List = payload.ma5 || [];
                    const ma20List = payload.ma20 || [];
                    const vwapList = payload.vwap || [];
                    const volList = payload.volumes || [];

                    candleSeries.setData(candles);
                    ma3Series.setData(ma3List);
                    ma5Series.setData(ma5List);
                    ma20Series.setData(ma20List);
                    vwapSeries.setData(vwapList);
                    volumeSeries.setData(volList);
                    candleSeries.setMarkers(payload.markers || []);

                    if (basePriceLine) {
                      candleSeries.removePriceLine(basePriceLine);
                      basePriceLine = null;
                    }
                    if (currentBasePrice > 0) {
                      basePriceLine = candleSeries.createPriceLine({
                        price: currentBasePrice,
                        color: "rgba(156, 163, 175, 0.75)",
                        lineWidth: 1.2,
                        lineStyle: LightweightCharts.LineStyle.Dotted,
                        axisLabelVisible: true,
                        title: "기준가"
                      });
                    }

                    if (avgBuyPriceLine) {
                      candleSeries.removePriceLine(avgBuyPriceLine);
                      avgBuyPriceLine = null;
                    }
                    if (payload.avgBuyPrice && payload.avgBuyPrice > 0) {
                      avgBuyPriceLine = candleSeries.createPriceLine({
                        price: payload.avgBuyPrice,
                        color: "#f59e0b",
                        lineWidth: 1.5,
                        lineStyle: LightweightCharts.LineStyle.Dashed,
                        axisLabelVisible: true,
                        title: "매수평균가"
                      });
                    }

                    const lastBar = candles.length > 0 ? candles[candles.length - 1] : null;
                    const lastVol = volList.length > 0 ? volList[volList.length - 1].value : null;
                    const lastM3 = ma3List.length > 0 ? ma3List[ma3List.length - 1].value : null;
                    const lastM5 = ma5List.length > 0 ? ma5List[ma5List.length - 1].value : null;
                    const lastM20 = ma20List.length > 0 ? ma20List[ma20List.length - 1].value : null;
                    const lastVW = vwapList.length > 0 ? vwapList[vwapList.length - 1].value : null;

                    latestSnapshot = { bar: lastBar, vol: lastVol, ma3: lastM3, ma5: lastM5, ma20: lastM20, vwap: lastVW };

                    const hud = document.getElementById("hud-overlay");
                    hud.style.color = payload.isDark ? "#e5e7eb" : "#1f2937";
                    hud.innerHTML = renderHudHTML(lastBar, lastVol, lastM3, lastM5, lastM20, lastVW);

                    if (!hasInitializedFit || symbolChanged || payload.resetZoom) {
                      chart.timeScale().fitContent();
                      hasInitializedFit = true;
                    }
                  };
                </script>
                </body>
                </html>
                """
            }
        }
