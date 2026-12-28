// [블럭 1/7]
// ============================================================================
// 파일명: LiveSymbolMetricsPanelView.swift
// 설명: 바스켓 그룹 전환 시 종목 카드 즉시 교체, 가로 1행 연속 스크롤, 키보드 화살표 탐색 및 애프터마켓 10호가 '종'·'저' 배지를 지원하는 모듈
// 변경이력:
// 1. 2026-12-26 15:12, 현재 보유 중인 종목의 카드 테두리를 굵은 강조 테두리(2.8pt)와 보유 수량 배지로 구별
// 2. 2026-12-26 19:42, 10호가 클릭 가격 연동 및 지정가·시장가 수동 매수·매도 원클릭 주문 패널(SymbolManualOrderBar) 추가
// 3. 2026-12-27 10:32, 서버 시세 수신 전에도 로컬 DB 전일종가·보유단가 기반 초기 스냅샷을 0초 만에 동시 렌더링해 순차 출렁임 제거
// 4. 2026-12-27 14:25, 세로 다중 행 그리드를 가로 1행 연속 스크롤(ScrollView(.horizontal) + LazyHStack)로 전환하고 키보드 화살표 스크롤 지원 추가
// 5. 2026-12-27 14:35, 참조 타입 BasketHorizontalNavController 도입으로 SwiftUI 값 복사 캡처 문제를 해결해 키보드 화살표(←/→, ↑/↓) 즉시 작동 보장
// 6. 2026-12-28 15:46, 애프터마켓 시간대(15:40~20:00 KST) 10호가창 중앙 호가 셀에 정규장 종가('종') 및 당일 저가('저') 배지 표시 추가
// 7. 2026-12-28 23:55, 바스켓 그룹 전환 시 LazyHStack 뷰 재사용으로 이전 바스켓 카드가 남는 현상을 방지하기 위해 바스켓·종목 시그니처(.id) 바인딩 추가
// ============================================================================

import SwiftUI
import AppKit
import Combine

/// 가로 바스켓 카드 인덱스 및 키보드 화살표 이벤트 상태를 참조 타입으로 관리하는 컨트롤러 클래스
@MainActor
final class BasketHorizontalNavController: ObservableObject {
    @Published var focusedIndex: Int = 0
    @Published var scrollTriggerID: UUID = UUID()
    
    var totalCount: Int = 0
    var pageStep: Int = 1
    private var keyMonitorToken: Any?
    
    func startKeyMonitoring() {
        stopKeyMonitoring()
        keyMonitorToken = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self else { return event }
            
            // 텍스트 입력창(단가, 수량, 종목 검색 등)에 커서가 있는 경우 일반 텍스트 편집 우선
            if let firstResponder = NSApp.keyWindow?.firstResponder, firstResponder is NSTextView {
                return event
            }
            // 모달 시트나 알림창이 열려 있는 동안에는 메인 바스켓 스크롤 가로채기 방지
            if NSApp.keyWindow?.sheetParent != nil {
                return event
            }
            
            guard self.totalCount > 0 else { return event }
            
            switch event.keyCode {
            case 123: // 왼쪽 화살표 (←): 카드 1장 이전
                self.moveBy(-1)
                return nil
            case 124: // 오른쪽 화살표 (→): 카드 1장 다음
                self.moveBy(1)
                return nil
            case 126: // 위쪽 화살표 (↑): 한 화면 표시 카드 개수만큼 이전
                self.moveBy(-max(1, self.pageStep))
                return nil
            case 125: // 아래쪽 화살표 (↓): 한 화면 표시 카드 개수만큼 다음
                self.moveBy(max(1, self.pageStep))
                return nil
            default:
                return event
            }
        }
    }
    
    func stopKeyMonitoring() {
        if let token = keyMonitorToken {
            NSEvent.removeMonitor(token)
            keyMonitorToken = nil
        }
    }
    
    func moveBy(_ delta: Int) {
        guard totalCount > 0 else { return }
        let clamped = min(totalCount - 1, max(0, focusedIndex + delta))
        focusedIndex = clamped
        scrollTriggerID = UUID()
    }
    
    func selectIndex(_ index: Int) {
        guard totalCount > 0 else { return }
        let clamped = min(totalCount - 1, max(0, index))
        focusedIndex = clamped
    }
}
// [블럭 2/7]
/// 바스켓 종목별 실시간 전략 지표, 매매심리, 10호가 호가창 및 수동매매 가로 스크롤 패널 뷰 구조체
struct LiveSymbolMetricsPanelView: View {
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var coordinator: AutoTradingCoordinator
    @ObservedObject var nameResolver: StockNameResolver
    @ObservedObject var viewModel: TradingDashboardViewModel
    
    @StateObject private var navController = BasketHorizontalNavController()
    @State private var showAllOrderBooks: Bool = true
    @State private var selectedOrderPriceMap: [String: Int] = [:]
    @State private var viewportWidth: CGFloat = 1080
    
    private var cardWidth: CGFloat { 355 * fontScale }
    private let cardSpacing: CGFloat = 12
    
    private var visibleCardsPerPage: Int {
        let unitWidth = cardWidth + cardSpacing
        guard unitWidth > 0 else { return 1 }
        return max(1, Int((viewportWidth + cardSpacing) / unitWidth))
    }
    
    private var basketRenderSignature: String {
        let joined = viewModel.watchlist.joined(separator: ",")
        return "\(viewModel.activeBasketGroupID)_\(joined)_\(showAllOrderBooks)"
    }
    
    var body: some View {
        let totalCount = viewModel.watchlist.count
        let pageCount = visibleCardsPerPage
        
        VStack(alignment: .leading, spacing: 10) {
            panelHeaderView(totalCount: totalCount, pageCount: pageCount)
            
            if viewModel.watchlist.isEmpty {
                Text("감시 바스켓에 등록된 종목이 없습니다.")
                    .scaledFont(size: 12, scale: fontScale)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 12)
            } else {
                GeometryReader { geo in
                    ScrollViewReader { scrollProxy in
                        ScrollView(.horizontal, showsIndicators: true) {
                            LazyHStack(alignment: .top, spacing: cardSpacing) {
                                ForEach(Array(viewModel.watchlist.enumerated()), id: \.offset) { index, symbol in
                                    symbolMetricCard(symbol: symbol, index: index)
                                        .frame(width: cardWidth)
                                        .id("\(viewModel.activeBasketGroupID)_\(symbol)_\(index)")
                                }
                            }
                            .padding(.bottom, 10)
                            .id(basketRenderSignature)
                        }
                        .onAppear {
                            viewportWidth = geo.size.width
                            navController.totalCount = totalCount
                            navController.pageStep = visibleCardsPerPage
                            navController.startKeyMonitoring()
                        }
                        .onChange(of: geo.size.width) { _, newWidth in
                            viewportWidth = newWidth
                            navController.pageStep = visibleCardsPerPage
                        }
                        .onChange(of: viewModel.activeBasketGroupID) { _, _ in
                            navController.focusedIndex = 0
                            navController.totalCount = viewModel.watchlist.count
                            if let firstSym = viewModel.watchlist.first {
                                scrollProxy.scrollTo("\(viewModel.activeBasketGroupID)_\(firstSym)_0", anchor: .leading)
                            }
                        }
                        .onChange(of: totalCount) { _, newTotal in
                            navController.totalCount = newTotal
                            navController.pageStep = visibleCardsPerPage
                            if newTotal == 0 {
                                navController.focusedIndex = 0
                            } else if navController.focusedIndex >= newTotal {
                                navController.focusedIndex = newTotal - 1
                            }
                        }
                        .onChange(of: navController.scrollTriggerID) { _, _ in
                            let target = navController.focusedIndex
                            guard target >= 0 && target < viewModel.watchlist.count else { return }
                            let targetSym = viewModel.watchlist[target]
                            let targetID = "\(viewModel.activeBasketGroupID)_\(targetSym)_\(target)"
                            let anchorUnit: UnitPoint = (target >= max(0, totalCount - visibleCardsPerPage)) ? .trailing : .leading
                            withAnimation(.easeOut(duration: 0.20)) {
                                scrollProxy.scrollTo(targetID, anchor: anchorUnit)
                            }
                        }
                        .onDisappear {
                            navController.stopKeyMonitoring()
                        }
                    }
                }
            }
        }
        .padding(16)
    }
    
    private func panelHeaderView(totalCount: Int, pageCount: Int) -> some View {
        let displayIdx = totalCount > 0 ? min(navController.focusedIndex + 1, totalCount) : 0
        let basketTitle = viewModel.activeBasketGroup?.name ?? "감시 바스켓"
        
        return HStack(spacing: 8) {
            Text("\(basketTitle) · 실시간 지표 & 10호가")
                .scaledFont(size: 14, weight: .bold, scale: fontScale)
                .lineLimit(1)
            
            if totalCount > 0 {
                HStack(spacing: 4) {
                    Button {
                        navController.moveBy(-1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .scaledFont(size: 10, weight: .bold, scale: fontScale)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(navController.focusedIndex <= 0)
                    
                    Text("\(displayIdx) / \(totalCount)")
                        .scaledFont(size: 10.5, weight: .bold, design: .monospaced, scale: fontScale)
                        .foregroundColor(.accentColor)
                    
                    Button {
                        navController.moveBy(1)
                    } label: {
                        Image(systemName: "chevron.right")
                            .scaledFont(size: 10, weight: .bold, scale: fontScale)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(navController.focusedIndex >= totalCount - 1)
                }
                
                Text("←/→ 1장씩 · ↑/↓ \(pageCount)장씩 이동")
                    .scaledFont(size: 10, weight: .medium, design: .monospaced, scale: fontScale)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.12)))
                    .foregroundColor(.secondary)
            }
            
            Spacer()
            
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    showAllOrderBooks.toggle()
                }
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
    // [블럭 3/7]
    private func symbolMetricCard(symbol: String, index: Int) -> some View {
        let holding = coordinator.accountSummary.holdings.first { $0.symbol == symbol && $0.quantity > 0 }
        let basePrice = resolveBasePrice(for: symbol)
        let metrics = resolveEffectiveMetrics(for: symbol, basePrice: basePrice, holding: holding)
        let stockName = nameResolver.displayName(for: symbol)
        let isMuted = coordinator.mutedSymbols.contains(symbol)
        let isHeld = holding != nil
        let isFocusedCard = (index == navController.focusedIndex)
        let afterMarketMarkers = resolveAfterMarketOrderBookMarkers(for: symbol, currentPrice: metrics?.currentPrice ?? 0)
        
        let borderColor: Color = isHeld
        ? .accentColor
        : (isFocusedCard ? Color.accentColor.opacity(0.65) : (isMuted ? Color.orange.opacity(0.45) : Color.secondary.opacity(0.25)))
        let borderWidth: CGFloat = isHeld ? 2.8 : (isFocusedCard ? 1.8 : 1.0)
        
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                cardTitleRow(
                    symbol: symbol,
                    stockName: stockName,
                    isMuted: isMuted,
                    heldQuantity: holding?.quantity
                )
                
                cardPriceRow(metrics: metrics, basePrice: basePrice)
                
                if let m = metrics {
                    sentimentGaugeView(score: m.sentimentScore, regime: m.sentimentRegime)
                }
                
                Divider()
                
                cardMovingAverageRow(metrics: metrics)
                cardFilterMetricsRow(metrics: metrics)
                
                if showAllOrderBooks, let m = metrics, m.currentPrice > 0 {
                    Divider()
                    OrderBook10LevelView(
                        metrics: m,
                        basePrice: basePrice,
                        isAfterMarket: afterMarketMarkers.isAfterMarket,
                        regularClosePrice: afterMarketMarkers.regularClosePrice,
                        intradayLowPrice: afterMarketMarkers.intradayLowPrice,
                        fontScale: fontScale,
                        onSelectPrice: { clickedPrice in
                            navController.selectIndex(index)
                            selectedOrderPriceMap[symbol] = clickedPrice
                        }
                    )
                }
                
                if let m = metrics, m.currentPrice > 0 {
                    Divider()
                    SymbolManualOrderBar(
                        symbol: symbol,
                        currentPrice: m.currentPrice,
                        selectedTickPrice: selectedOrderPriceMap[symbol],
                        heldQuantity: holding?.quantity ?? 0,
                        coordinator: coordinator,
                        fontScale: fontScale
                    )
                }
            }
            .padding(12)
        }
        .opacity(isMuted ? 0.78 : 1.0)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isHeld ? Color.accentColor.opacity(0.06) : Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(borderColor, lineWidth: borderWidth)
        )
        .onTapGesture {
            navController.selectIndex(index)
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
    }
    
    /// 애프터마켓 시간대(15:40~20:00 KST) 여부와 당일 1분봉 기준 정규장 종가('종') 및 당일 저가('저')를 산출하는 헬퍼 메서드
    private func resolveAfterMarketOrderBookMarkers(
        for symbol: String,
        currentPrice: Int
    ) -> (isAfterMarket: Bool, regularClosePrice: Int?, intradayLowPrice: Int?) {
        let seoulTZ = TimeZone(identifier: "Asia/Seoul")!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = seoulTZ
        let now = Date()
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        let nowMinutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        
        let sys = SystemSettingsStore.current
        let customSchedule = KRXMarketHolidayCalendar.customTradingSchedule(for: now)
        let closeMinutes = customSchedule.map { $0.closeHour * 60 + $0.closeMinute }
        ?? (sys.marketCloseHour * 60 + sys.marketCloseMinute)
        
        let afterMarketStart = max(closeMinutes + 10, 15 * 60 + 40)
        let isAfterMarket = (nowMinutes >= afterMarketStart && nowMinutes < (20 * 60))
        guard isAfterMarket else {
            return (false, nil, nil)
        }
        
        let oneMinBars = coordinator.liveCandlesMap[symbol]?[.min1] ?? .init()
        let todayBars = oneMinBars.filter { bar in
            let barDate = Date(timeIntervalSince1970: TimeInterval(bar.bucketStartEpoch))
            let bComps = cal.dateComponents([.year, .month, .day], from: barDate)
            return bComps.year == comps.year && bComps.month == comps.month && bComps.day == comps.day
        }
        
        // 정규장 마감 시각(예: 15:30) 이전 마지막 1분봉의 종가를 정규장 종가로 산출
        let regularSessionBars = todayBars.filter { bar in
            let barDate = Date(timeIntervalSince1970: TimeInterval(bar.bucketStartEpoch))
            let bComps = cal.dateComponents([.hour, .minute], from: barDate)
            let barMinutes = (bComps.hour ?? 0) * 60 + (bComps.minute ?? 0)
            return barMinutes <= closeMinutes
        }
        let regularClose = regularSessionBars.last?.close
        
        // 당일 전체 1분봉 및 현재가 기준 당일 최저가 산출
        var minLow = Int.max
        for bar in todayBars where bar.low > 0 && bar.low < minLow {
            minLow = bar.low
        }
        if currentPrice > 0 && currentPrice < minLow {
            minLow = currentPrice
        }
        let intradayLow = (minLow < Int.max) ? minLow : nil
        
        return (true, regularClose, intradayLow)
    }
    
    /// 실시간 지표 수신 전에도 로컬 DB 전일종가 또는 보유종목 단가로 즉시 초기 카드 스냅샷을 구성하는 헬퍼 메서드
    private func resolveEffectiveMetrics(
        for symbol: String,
        basePrice: Int,
        holding: HoldingPosition?
    ) -> SymbolLiveMetrics? {
        if let live = coordinator.liveMetricsMap[symbol] {
            return live
        }
        let fallbackPrice = holding?.currentPrice ?? basePrice
        guard fallbackPrice > 0 else { return nil }
        return SymbolLiveMetrics(
            symbol: symbol,
            lastUpdated: Date(),
            currentPrice: fallbackPrice,
            vwapPrice: fallbackPrice,
            vwapDeviationPercent: 0.0,
            angleMA3: 0.0,
            angleMA5: 0.0,
            angleMA20: 0.0,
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
    // [블럭 4/7]
    private func cardTitleRow(symbol: String, stockName: String, isMuted: Bool, heldQuantity: Int?) -> some View {
        HStack(spacing: 6) {
            Text(stockName)
                .scaledFont(size: 13, weight: .bold, scale: fontScale)
                .foregroundColor(isMuted ? .secondary : .primary)
            Text("(\(symbol))")
                .scaledFont(size: 11, design: .monospaced, scale: fontScale)
                .foregroundColor(.secondary)
            
            if let qty = heldQuantity, qty > 0 {
                Text("보유 \(CurrencyFormatter.formatDecimal(qty))주")
                    .scaledFont(size: 10, weight: .bold, design: .monospaced, scale: fontScale)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.accentColor.opacity(0.20)))
                    .foregroundColor(.accentColor)
                    .lineLimit(1)
            }
            
            Spacer()
            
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
    // [블럭 5/7]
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

// [블럭 6/7]
/// 개별 종목 카드 하단 수동 매수·매도(지정가/시장가 전환, 호가 클릭 가격 연동, 빠른 수량 비율 계산) 패널 뷰
private struct SymbolManualOrderBar: View {
    let symbol: String
    let currentPrice: Int
    let selectedTickPrice: Int?
    let heldQuantity: Int
    @ObservedObject var coordinator: AutoTradingCoordinator
    let fontScale: CGFloat
    
    @State private var orderType: OrderRequest.OrderType = .limit
    @State private var priceText: String = ""
    @State private var quantityText: String = "1"
    @State private var isSubmitting: Bool = false
    
    private var resolvedOrderPrice: Int {
        if orderType == .market {
            return currentPrice
        }
        let digits = priceText.filter { $0.isNumber }
        return Int(digits) ?? currentPrice
    }
    
    private var resolvedQuantity: Int {
        let digits = quantityText.filter { $0.isNumber }
        return max(0, Int(digits) ?? 0)
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("수동 주문")
                    .scaledFont(size: 10.5, weight: .bold, scale: fontScale)
                    .foregroundColor(.secondary)
                
                Picker("주문유형", selection: $orderType) {
                    Text("지정가").tag(OrderRequest.OrderType.limit)
                    Text("시장가").tag(OrderRequest.OrderType.market)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 112 * fontScale)
                
                Spacer()
                
                Text("주문총액: \(CurrencyFormatter.formatKRW(resolvedOrderPrice * resolvedQuantity))")
                    .scaledFont(size: 10, weight: .semibold, design: .monospaced, scale: fontScale)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            
            HStack(spacing: 6) {
                HStack(spacing: 3) {
                    Text("단가")
                        .scaledFont(size: 10, scale: fontScale)
                        .foregroundColor(.secondary)
                    
                    TextField("단가", text: $priceText)
                        .scaledFont(size: 11, weight: .bold, design: .monospaced, scale: fontScale)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .disabled(orderType == .market)
                        .onChange(of: priceText) { _, newValue in
                            let formatted = CurrencyFormatter.formatNumericString(newValue)
                            if formatted != newValue {
                                priceText = formatted
                            }
                        }
                    
                    Button("현재가") {
                        orderType = .limit
                        priceText = CurrencyFormatter.formatDecimal(currentPrice)
                    }
                    .scaledFont(size: 9.5, weight: .semibold, scale: fontScale)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                
                HStack(spacing: 3) {
                    Text("수량")
                        .scaledFont(size: 10, scale: fontScale)
                        .foregroundColor(.secondary)
                    
                    Button("-") {
                        let next = max(1, resolvedQuantity - 1)
                        quantityText = CurrencyFormatter.formatDecimal(next)
                    }
                    .scaledFont(size: 10, weight: .bold, scale: fontScale)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    
                    TextField("1", text: $quantityText)
                        .scaledFont(size: 11, weight: .bold, design: .monospaced, scale: fontScale)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 52 * fontScale)
                        .onChange(of: quantityText) { _, newValue in
                            let formatted = CurrencyFormatter.formatNumericString(newValue)
                            if formatted != newValue {
                                quantityText = formatted
                            }
                        }
                    
                    Button("+") {
                        let next = resolvedQuantity + 1
                        quantityText = CurrencyFormatter.formatDecimal(next)
                    }
                    .scaledFont(size: 10, weight: .bold, scale: fontScale)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            
            HStack(spacing: 5) {
                quickPresetButton(title: "매수25%") {
                    applyBuyRatioQuantity(0.25)
                }
                quickPresetButton(title: "매수50%") {
                    applyBuyRatioQuantity(0.50)
                }
                quickPresetButton(title: "매수최대") {
                    applyBuyRatioQuantity(1.0)
                }
                
                if heldQuantity > 0 {
                    quickPresetButton(title: "보유50%") {
                        let qty = max(1, heldQuantity / 2)
                        quantityText = CurrencyFormatter.formatDecimal(qty)
                    }
                    quickPresetButton(title: "전량") {
                        quantityText = CurrencyFormatter.formatDecimal(heldQuantity)
                    }
                }
                
                Spacer(minLength: 2)
                
                Button {
                    submitManualOrder(side: .buy)
                } label: {
                    Text("매수")
                        .scaledFont(size: 11, weight: .bold, scale: fontScale)
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.small)
                .disabled(isSubmitting || resolvedQuantity <= 0 || resolvedOrderPrice <= 0)
                
                Button {
                    submitManualOrder(side: .sell)
                } label: {
                    Text("매도")
                        .scaledFont(size: 11, weight: .bold, scale: fontScale)
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .controlSize(.small)
                .disabled(isSubmitting || heldQuantity <= 0 || resolvedQuantity <= 0 || resolvedOrderPrice <= 0)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .windowBackgroundColor).opacity(0.6)))
        .onAppear {
            if priceText.isEmpty && currentPrice > 0 {
                priceText = CurrencyFormatter.formatDecimal(currentPrice)
            }
        }
        .onChange(of: selectedTickPrice) { _, newTick in
            if let tick = newTick, tick > 0 {
                orderType = .limit
                priceText = CurrencyFormatter.formatDecimal(tick)
            }
        }
    }
    
    private func quickPresetButton(title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .scaledFont(size: 9.5, weight: .medium, scale: fontScale)
            .buttonStyle(.bordered)
            .controlSize(.mini)
    }
    
    private func applyBuyRatioQuantity(_ ratio: Double) {
        let unitPrice = max(1, resolvedOrderPrice)
        let deposit = coordinator.accountSummary.depositAmount
        let budgetCap = coordinator.currentMaxBudgetPerSymbol
        let usable = min(deposit, budgetCap)
        let targetAmount = Int(Double(usable) * ratio)
        let qty = max(1, targetAmount / unitPrice)
        quantityText = CurrencyFormatter.formatDecimal(qty)
    }
    
    private func submitManualOrder(side: OrderRequest.Side) {
        let qty = resolvedQuantity
        let price = resolvedOrderPrice
        guard qty > 0, price > 0, !isSubmitting else { return }
        isSubmitting = true
        Task {
            await coordinator.placeManualOrder(
                symbol: symbol,
                side: side,
                orderType: orderType,
                quantity: qty,
                price: price
            )
            isSubmitting = false
        }
    }
}

// [블럭 7/7]
/// 실시간 10단계 호가창(좌상단 매도잔량 · 중앙 호가·등락률 및 애프터마켓 '종'/'저' 배지 · 좌하단 실시간 체결 · 우하단 매수잔량) 전용 서브뷰
private struct OrderBook10LevelView: View {
    let metrics: SymbolLiveMetrics
    let basePrice: Int
    let isAfterMarket: Bool
    let regularClosePrice: Int?
    let intradayLowPrice: Int?
    let fontScale: CGFloat
    var onSelectPrice: ((Int) -> Void)? = nil
    
    var body: some View {
        let resolved = resolveDisplayOrderBook()
        let asks = resolved.asks
        let bids = resolved.bids
        let trades = Array(metrics.recentTrades.prefix(10))
        let maxVol = computeMaxVolume(asks: asks, bids: bids)
        
        VStack(spacing: 2) {
            HStack {
                Text("매도잔량")
                    .foregroundColor(.blue)
                Spacer()
                Text(metrics.askLevels.isEmpty ? "10호가 (클릭 시 단가 입력)" : "10호가 · 클릭 시 단가 입력")
                    .foregroundColor(.secondary)
                Spacer()
                Text("매수잔량")
                    .foregroundColor(.red)
            }
            .scaledFont(size: 9, weight: .bold, scale: fontScale)
            .padding(.bottom, 2)
            
            ForEach(asks) { level in
                askRowView(level: level, maxVol: maxVol)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        onSelectPrice?(level.price)
                    }
            }
            
            Divider()
                .padding(.vertical, 1)
            
            ForEach(Array(bids.enumerated()), id: \.element.id) { idx, level in
                let tradeRecord = idx < trades.count ? trades[idx] : nil
                bidWithBottomLeftTradeRow(level: level, maxVol: maxVol, trade: tradeRecord)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        onSelectPrice?(level.price)
                    }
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
    
    /// 실시간 0D 호가가 있으면 그대로 사용하고, 장 마감/워밍업 직후 비어 있으면 현재가 기준 KRX 표준 10호가 그리드를 생성하는 헬퍼 메서드
    private func resolveDisplayOrderBook() -> (asks: [OrderBookLevel], bids: [OrderBookLevel]) {
        if !metrics.askLevels.isEmpty || !metrics.bidLevels.isEmpty {
            return (Array(metrics.askLevels.suffix(10)), Array(metrics.bidLevels.prefix(10)))
        }
        let price = max(1, metrics.currentPrice)
        let tick = krxTickUnit(for: price)
        var fallbackAsks: [OrderBookLevel] = .init()
        var fallbackBids: [OrderBookLevel] = .init()
        for step in stride(from: 10, through: 1, by: -1) {
            fallbackAsks.append(OrderBookLevel(price: price + (step * tick), volume: 0))
        }
        for step in 0..<10 {
            let bidPrice = max(tick, price - (step * tick))
            fallbackBids.append(OrderBookLevel(price: bidPrice, volume: 0))
        }
        return (fallbackAsks, fallbackBids)
    }
    
    private func krxTickUnit(for price: Int) -> Int {
        switch price {
        case ..<2_000: return 1
        case ..<5_000: return 5
        case ..<20_000: return 10
        case ..<50_000: return 50
        case ..<200_000: return 100
        case ..<500_000: return 500
        default: return 1_000
        }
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
        let isRegularClose = isAfterMarket && (regularClosePrice == price)
        let isIntradayLow = isAfterMarket && (intradayLowPrice == price)
        
        return HStack(spacing: 2.5) {
            Text(LiveSymbolMetricsPanelView.formatCurrency(price))
                .scaledFont(size: 10, weight: .bold, design: .monospaced, scale: fontScale)
                .foregroundColor(pColor)
                .lineLimit(1)
            
            Text(formattedTickChangeRate(for: price))
                .scaledFont(size: 8.5, weight: .medium, design: .monospaced, scale: fontScale)
                .foregroundColor(pColor.opacity(0.9))
                .lineLimit(1)
            
            if isRegularClose {
                Text("종")
                    .scaledFont(size: 7.5, weight: .bold, scale: fontScale)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 0.5)
                    .background(RoundedRectangle(cornerRadius: 2.5).fill(Color.orange.opacity(0.24)))
                    .foregroundColor(.orange)
                    .lineLimit(1)
            }
            
            if isIntradayLow {
                Text("저")
                    .scaledFont(size: 7.5, weight: .bold, scale: fontScale)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 0.5)
                    .background(RoundedRectangle(cornerRadius: 2.5).fill(Color.blue.opacity(0.24)))
                    .foregroundColor(.blue)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 3)
        .frame(width: 132, alignment: .center)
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

