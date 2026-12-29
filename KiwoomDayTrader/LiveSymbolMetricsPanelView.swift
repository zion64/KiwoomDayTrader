// [LiveSymbolMetricsPanelView.swift - 블럭 1/9]
// ============================================================================
// 파일명: LiveSymbolMetricsPanelView.swift
// 설명: 바스켓 그룹 전환 시 종목 카드 즉시 교체, 가로 1행 연속 스크롤, 키보드 화살표 탐색, 당일 공식 시·고·저·종 호가 배지 및 매도호가 우측 기준가·시고저 요약 패널 모듈
// 변경이력:
// 1. 2026-12-26 15:12, 현재 보유 중인 종목의 카드 테두리를 굵은 강조 테두리(2.8pt)와 보유 수량 배지로 구별
// 2. 2026-12-26 19:42, 10호가 클릭 가격 연동 및 지정가·시장가 수동 매수·매도 원클릭 주문 패널(SymbolManualOrderBar) 추가
// 3. 2026-12-27 10:32, 서버 시세 수신 전에도 로컬 DB 전일종가·보유단가 기반 초기 스냅샷을 0초 만에 동시 렌더링해 순차 출렁임 제거
// 4. 2026-12-27 14:25, 세로 다중 행 그리드를 가로 1행 연속 스크롤(ScrollView(.horizontal) + LazyHStack)로 전환하고 키보드 화살표 스크롤 지원 추가
// 5. 2026-12-27 14:35, 참조 타입 BasketHorizontalNavController 도입으로 SwiftUI 값 복사 캡처 문제를 해결해 키보드 화살표(←/→, ↑/↓) 즉시 작동 보장
// 6. 2026-12-28 15:46, 애프터마켓 시간대(15:40~20:00 KST) 10호가창 중앙 호가 셀에 정규장 종가('종') 및 당일 저가('저') 배지 표시 추가
// 7. 2026-12-28 23:55, 바스켓 그룹 전환 시 LazyHStack 뷰 재사용으로 이전 바스켓 카드가 남는 현상을 방지하기 위해 바스켓·종목 시그니처(.id) 바인딩 추가
// 8. 2026-12-29 08:38, 수동 주문 기본 수량을 헤더바 종목당 투입한도액 ÷ 현재가(최소 1주)로 자동 계산 세팅 및 전체 문서 주석 보강
// 9. 2026-12-29 17:04, 10호가 중앙 가격·등락률·배지 열이 좌우로 밀리지 않도록 고정 폭 칼럼 슬롯 수직 정렬 적용
// 10. 2026-12-29 17:24, 키움 0B 실시간 공식 시가(16)·고가(17)·저가(18) 우선 매칭으로 '시'·'고'·'저'·'종' 호가 배지 오차 0원 달성 및 수동 주문 단가 실시간 현재가 자동 동기화
// 11. 2026-12-29 17:49, coordinator.regularClosePriceMap 연동으로 애프터마켓 '종' 배지 영구 보존 및 매도호가 우측(매수잔량 아래) 기준가·시가·고가·저가 미니 패널 배치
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
    
    /// 로컬 키보드 이벤트 모니터를 등록하여 좌/우·상/하 화살표 키로 바스켓 카드를 탐색할 수 있도록 시작하는 메서드
    func startKeyMonitoring() {
        stopKeyMonitoring()
        keyMonitorToken = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self else { return event }
            
            if let firstResponder = NSApp.keyWindow?.firstResponder, firstResponder is NSTextView {
                return event
            }
            if NSApp.keyWindow?.sheetParent != nil {
                return event
            }
            
            guard self.totalCount > 0 else { return event }
            
            switch event.keyCode {
            case 123:
                self.moveBy(-1)
                return nil
            case 124:
                self.moveBy(1)
                return nil
            case 126:
                self.moveBy(-max(1, self.pageStep))
                return nil
            case 125:
                self.moveBy(max(1, self.pageStep))
                return nil
            default:
                return event
            }
        }
    }
    
    /// 등록된 로컬 키보드 이벤트 모니터를 해제하는 메서드
    func stopKeyMonitoring() {
        if let token = keyMonitorToken {
            NSEvent.removeMonitor(token)
            keyMonitorToken = nil
        }
    }
    
    /// 현재 포커스된 카드 인덱스를 지정된 간격(delta)만큼 이동하고 스크롤 트리거를 갱신하는 메서드
    func moveBy(_ delta: Int) {
        guard totalCount > 0 else { return }
        let clamped = min(totalCount - 1, max(0, focusedIndex + delta))
        focusedIndex = clamped
        scrollTriggerID = UUID()
    }
    
    /// 사용자가 직접 클릭한 카드 인덱스로 포커스 위치를 설정하는 메서드
    func selectIndex(_ index: Int) {
        guard totalCount > 0 else { return }
        let clamped = min(totalCount - 1, max(0, index))
        focusedIndex = clamped
    }
}
// [LiveSymbolMetricsPanelView.swift - 블럭 2/9]
/// 바스켓 종목별 실시간 전략 지표, 매매심리, 10호가 호가창 및 수동매매 가로 스크롤 패널 뷰 구조체
struct LiveSymbolMetricsPanelView: View {
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var coordinator: AutoTradingCoordinator
    @ObservedObject var nameResolver: StockNameResolver
    @ObservedObject var viewModel: TradingDashboardViewModel
    
    @StateObject private var navController = BasketHorizontalNavController()
    @State private var showAllOrderBooks: Bool = true
    @State private var selectedOrderPriceMap: [String: Int] = .init()
    @State private var viewportWidth: CGFloat = 1080
    
    /// 글꼴 배율에 비례해 계산된 개별 종목 카드 가로 너비 프로퍼티
    private var cardWidth: CGFloat { 355 * fontScale }
    private let cardSpacing: CGFloat = 12
    
    /// 현재 뷰포트 가로 폭 안에 한 번에 표시되는 카드 개수를 계산하는 프로퍼티
    private var visibleCardsPerPage: Int {
        let unitWidth = cardWidth + cardSpacing
        guard unitWidth > 0 else { return 1 }
        return max(1, Int((viewportWidth + cardSpacing) / unitWidth))
    }
    
    /// 바스켓 전환·종목 추가/삭제·호가 접기 상태 변화를 감지해 LazyHStack을 즉시 갱신하기 위한 시그니처 프로퍼티
    private var basketRenderSignature: String {
        let joined = viewModel.watchlist.joined(separator: ",")
        return viewModel.activeBasketGroupID + "_" + joined + "_" + String(showAllOrderBooks)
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
                                        .id(viewModel.activeBasketGroupID + "_" + symbol + "_" + String(index))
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
                                scrollProxy.scrollTo(viewModel.activeBasketGroupID + "_" + firstSym + "_0", anchor: .leading)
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
                            let targetID = viewModel.activeBasketGroupID + "_" + targetSym + "_" + String(target)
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
    
    /// 바스켓 제목, 카드 내비게이션(< 1 / N >), 전체 호가창 접기/펼치기 및 활성 전략 배지를 표시하는 상단 헤더 뷰
    private func panelHeaderView(totalCount: Int, pageCount: Int) -> some View {
        let displayIdx = totalCount > 0 ? min(navController.focusedIndex + 1, totalCount) : 0
        let basketTitle = viewModel.activeBasketGroup?.name ?? "감시 바스켓"
        
        return HStack(spacing: 8) {
            Text(basketTitle + " · 실시간 지표 & 10호가")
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
                    
                    Text(String(displayIdx) + " / " + String(totalCount))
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
                
                Text("←/→ 1장씩 · ↑/↓ " + String(pageCount) + "장씩 이동")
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
            
            Text("활성 전략: " + viewModel.selectedStrategyMode.rawValue)
                .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                .foregroundColor(.accentColor)
        }
    }
    // [LiveSymbolMetricsPanelView.swift - 블럭 3/9]
    /// 개별 종목의 현재가·VWAP·매매심리·이평선 각도·10호가창·수동 주문 바를 렌더링하는 카드 뷰 메서드
    private func symbolMetricCard(symbol: String, index: Int) -> some View {
        let holding = coordinator.accountSummary.holdings.first { $0.symbol == symbol && $0.quantity > 0 }
        let basePrice = resolveBasePrice(for: symbol)
        let metrics = resolveEffectiveMetrics(for: symbol, basePrice: basePrice, holding: holding)
        let stockName = nameResolver.displayName(for: symbol)
        let isMuted = coordinator.mutedSymbols.contains(symbol)
        let isHeld = holding != nil
        let isFocusedCard = (index == navController.focusedIndex)
        let ohlcMarkers = resolveIntradayOHLCOrderBookMarkers(for: symbol, metrics: metrics)
        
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
                        openPrice: ohlcMarkers.openPrice,
                        highPrice: ohlcMarkers.highPrice,
                        lowPrice: ohlcMarkers.lowPrice,
                        regularClosePrice: ohlcMarkers.regularClosePrice,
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
    
    /// 키움 0B 실시간 공식 시가(16)·고가(17)·저가(18) 및 coordinator.regularClosePriceMap을 사용해 당일 시·고·저·종 호가 가격을 산출하는 헬퍼 메서드
    private func resolveIntradayOHLCOrderBookMarkers(
        for symbol: String,
        metrics: SymbolLiveMetrics?
    ) -> (openPrice: Int?, highPrice: Int?, lowPrice: Int?, regularClosePrice: Int?) {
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
        
        let oneMinBars = coordinator.liveCandlesMap[symbol]?[.min1] ?? .init()
        let todayBars = oneMinBars.filter { bar in
            let barDate = Date(timeIntervalSince1970: TimeInterval(bar.bucketStartEpoch))
            let bComps = cal.dateComponents([.year, .month, .day], from: barDate)
            return bComps.year == comps.year && bComps.month == comps.month && bComps.day == comps.day
        }
        
        let officialOpen = (metrics?.intradayOpenPrice ?? 0) > 0 ? metrics?.intradayOpenPrice : nil
        let officialHigh = (metrics?.intradayHighPrice ?? 0) > 0 ? metrics?.intradayHighPrice : nil
        let officialLow = (metrics?.intradayLowPrice ?? 0) > 0 ? metrics?.intradayLowPrice : nil
        
        var fallbackHigh = 0
        var fallbackLow = Int.max
        for bar in todayBars {
            if bar.high > fallbackHigh { fallbackHigh = bar.high }
            if bar.low > 0 && bar.low < fallbackLow { fallbackLow = bar.low }
        }
        let openPrice = officialOpen ?? todayBars.first(where: { $0.open > 0 })?.open
        let highPrice = officialHigh ?? (fallbackHigh > 0 ? fallbackHigh : nil)
        let lowPrice = officialLow ?? (fallbackLow < Int.max ? fallbackLow : nil)
        
        let afterMarketStart = max(closeMinutes + 10, 15 * 60 + 40)
        let isAfterMarketOrClosed = nowMinutes >= afterMarketStart
        let regularClosePrice: Int?
        if isAfterMarketOrClosed {
            if let preservedClose = coordinator.regularClosePriceMap[symbol], preservedClose > 0 {
                regularClosePrice = preservedClose
            } else {
                let regularSessionBars = todayBars.filter { bar in
                    let barDate = Date(timeIntervalSince1970: TimeInterval(bar.bucketStartEpoch))
                    let bComps = cal.dateComponents([.hour, .minute], from: barDate)
                    let barMinutes = (bComps.hour ?? 0) * 60 + (bComps.minute ?? 0)
                    return barMinutes <= closeMinutes
                }
                regularClosePrice = regularSessionBars.last?.close
            }
        } else {
            regularClosePrice = nil
        }
        
        return (openPrice, highPrice, lowPrice, regularClosePrice)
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
            intradayOpenPrice: 0,
            intradayHighPrice: 0,
            intradayLowPrice: 0,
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
    // [LiveSymbolMetricsPanelView.swift - 블럭 4/9]
    /// 종목명, 종목코드, 보유 수량 배지 및 매수 활성/일시중지 토글 버튼을 표시하는 카드 상단 타이틀 행
    private func cardTitleRow(symbol: String, stockName: String, isMuted: Bool, heldQuantity: Int?) -> some View {
        HStack(spacing: 6) {
            Text(stockName)
                .scaledFont(size: 13, weight: .bold, scale: fontScale)
                .foregroundColor(isMuted ? .secondary : .primary)
            Text("(" + symbol + ")")
                .scaledFont(size: 11, design: .monospaced, scale: fontScale)
                .foregroundColor(.secondary)
            
            if let qty = heldQuantity, qty > 0 {
                Text("보유 " + CurrencyFormatter.formatDecimal(qty) + "주")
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
    
    /// 기준가(전일종가), 현재가(전일대비 등락폭·등락률) 및 장중 VWAP 이격도를 표시하는 가격 정보 행
    @ViewBuilder
    private func cardPriceRow(metrics: SymbolLiveMetrics?, basePrice: Int) -> some View {
        if let m = metrics {
            VStack(alignment: .leading, spacing: 3) {
                if basePrice > 0 {
                    HStack(spacing: 5) {
                        Text("기준가: " + Self.formatCurrency(basePrice) + "원")
                            .scaledFont(size: 11, weight: .medium, design: .monospaced, scale: fontScale)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        
                        Spacer(minLength: 0)
                    }
                }
                
                HStack(spacing: 5) {
                    Text("현재가: " + Self.formatCurrency(m.currentPrice) + "원")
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
    
    /// 선택된 분봉 기준 3이평·5이평·20이평 상승 각도를 배지 형태로 나란히 표시하는 행
    private func cardMovingAverageRow(metrics: SymbolLiveMetrics?) -> some View {
        let tfTag = viewModel.selectedMATimeframe.rawValue
        return VStack(alignment: .leading, spacing: 4) {
            Text("이평선 상승 각도 (" + tfTag + " 기준)")
                .scaledFont(size: 10, weight: .semibold, scale: fontScale)
                .foregroundColor(.secondary)
            
            HStack(spacing: 8) {
                anglePill(label: "3이평 (MA3)", angle: metrics?.angleMA3, isActive: viewModel.useMA3Angle, threshold: viewModel.minAngleMA3)
                anglePill(label: "5이평 (MA5)", angle: metrics?.angleMA5, isActive: viewModel.useMA5Angle, threshold: viewModel.minAngleMA5)
                anglePill(label: "20이평 (MA20)", angle: metrics?.angleMA20, isActive: viewModel.useMA20Angle, threshold: viewModel.minAngleMA20)
            }
        }
    }
    
    // [LiveSymbolMetricsPanelView.swift - 블럭 5/9]
    /// 호가잔량비, 체결강도, 가격방어율, 허수취소율 4대 핵심 수급 지표를 한 행에 표시하는 뷰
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
    
    /// 당일 시가 또는 전일종가(기준가)를 로컬 마스터 DB와 분봉 데이터에서 산출하는 헬퍼 메서드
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
    
    /// 실시간 참여자 매매심리 점수(0~100점)와 국면 라벨을 가로 게이지 형태로 표시하는 뷰
    private func sentimentGaugeView(score: Int, regime: MarketSentimentRegime) -> some View {
        let color = sentimentColor(for: regime)
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("매매심리")
                    .scaledFont(size: 10, scale: fontScale)
                    .foregroundColor(.secondary)
                Spacer()
                Text(regime.rawValue + " (" + String(score) + "점)")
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
    
    /// 매매심리 국면 열거형에 대응하는 시인성 색상을 반환하는 헬퍼 메서드
    private func sentimentColor(for regime: MarketSentimentRegime) -> Color {
        switch regime {
        case .panicSell: return .blue
        case .bearishCaution: return .cyan
        case .neutral: return .secondary
        case .bullishConviction: return .green
        case .extremeFOMO: return .red
        }
    }
    
    /// 개별 이동평균선 각도 배지(활성 여부 및 기준각 통과 시 빨간색 강조)를 생성하는 헬퍼 메서드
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
    
    /// 개별 수급 지표 라벨과 수치(통과 시 초록색 강조)를 표시하는 헬퍼 메서드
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
    
    /// 정수 금액을 천 단위 콤마 문자열로 포맷팅하는 정적 헬퍼 메서드
    static func formatCurrency(_ amount: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: amount)) ?? String(amount)
    }
}

// [LiveSymbolMetricsPanelView.swift - 블럭 6/9]
/// 개별 종목 카드 하단 수동 매수·매도(지정가/시장가 전환, 호가 클릭 가격 연동, 실시간 현재가 자동 동기화 및 투입한도액 기반 기본 수량 계산) 패널 뷰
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
    @State private var hasUserEditedPrice: Bool = false
    @State private var hasUserEditedQuantity: Bool = false
    @State private var isSubmitting: Bool = false
    
    /// 현재 선택된 주문유형(지정가/시장가)에 따라 실제 적용될 주문 단가를 계산하는 프로퍼티
    private var resolvedOrderPrice: Int {
        if orderType == .market {
            return currentPrice
        }
        let digits = priceText.filter { $0.isNumber }
        return Int(digits) ?? currentPrice
    }
    
    /// 입력창 텍스트에서 유효한 주문 수량(0 이상 정수)을 파싱하는 프로퍼티
    private var resolvedQuantity: Int {
        let digits = quantityText.filter { $0.isNumber }
        return max(0, Int(digits) ?? 0)
    }
    
    /// 헤더바에 설정된 종목당 투입한도액을 현재가로 나눈 기본 매수 수량(최소 1주)을 계산하는 헬퍼 메서드
    private func computeDefaultBudgetQuantity(unitPrice: Int) -> Int {
        let safePrice = max(1, unitPrice)
        let budget = max(0, coordinator.currentMaxBudgetPerSymbol)
        return max(1, budget / safePrice)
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
                
                Text("주문총액: " + CurrencyFormatter.formatKRW(resolvedOrderPrice * resolvedQuantity))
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
                        .onChange(of: priceText) { oldVal, newValue in
                            let formatted = CurrencyFormatter.formatNumericString(newValue)
                            if formatted != newValue {
                                priceText = formatted
                            }
                            if !oldVal.isEmpty && formatted != CurrencyFormatter.formatDecimal(currentPrice) {
                                hasUserEditedPrice = true
                            }
                        }
                    
                    Button("현재가") {
                        orderType = .limit
                        hasUserEditedPrice = false
                        priceText = CurrencyFormatter.formatDecimal(currentPrice)
                        if !hasUserEditedQuantity {
                            let defaultQty = computeDefaultBudgetQuantity(unitPrice: currentPrice)
                            quantityText = CurrencyFormatter.formatDecimal(defaultQty)
                        }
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
                        hasUserEditedQuantity = true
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
                        hasUserEditedQuantity = true
                        let next = resolvedQuantity + 1
                        quantityText = CurrencyFormatter.formatDecimal(next)
                    }
                    .scaledFont(size: 10, weight: .bold, scale: fontScale)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            
            // [LiveSymbolMetricsPanelView.swift - 블럭 7/9]
            HStack(spacing: 5) {
                quickPresetButton(title: "매수25%") {
                    hasUserEditedQuantity = true
                    applyBuyRatioQuantity(0.25)
                }
                quickPresetButton(title: "매수50%") {
                    hasUserEditedQuantity = true
                    applyBuyRatioQuantity(0.50)
                }
                quickPresetButton(title: "매수최대") {
                    hasUserEditedQuantity = true
                    applyBuyRatioQuantity(1.0)
                }
                
                if heldQuantity > 0 {
                    quickPresetButton(title: "보유50%") {
                        hasUserEditedQuantity = true
                        let qty = max(1, heldQuantity / 2)
                        quantityText = CurrencyFormatter.formatDecimal(qty)
                    }
                    quickPresetButton(title: "전량") {
                        hasUserEditedQuantity = true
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
            if !hasUserEditedPrice && currentPrice > 0 {
                priceText = CurrencyFormatter.formatDecimal(currentPrice)
            }
            if !hasUserEditedQuantity && currentPrice > 0 {
                let defaultQty = computeDefaultBudgetQuantity(unitPrice: currentPrice)
                quantityText = CurrencyFormatter.formatDecimal(defaultQty)
            }
        }
        .onChange(of: currentPrice) { _, newPrice in
            guard newPrice > 0 else { return }
            if !hasUserEditedPrice {
                priceText = CurrencyFormatter.formatDecimal(newPrice)
            }
            if !hasUserEditedQuantity {
                let defaultQty = computeDefaultBudgetQuantity(unitPrice: newPrice)
                quantityText = CurrencyFormatter.formatDecimal(defaultQty)
            }
        }
        .onChange(of: coordinator.currentMaxBudgetPerSymbol) { _, _ in
            if !hasUserEditedQuantity && currentPrice > 0 {
                let defaultQty = computeDefaultBudgetQuantity(unitPrice: resolvedOrderPrice)
                quantityText = CurrencyFormatter.formatDecimal(defaultQty)
            }
        }
        .onChange(of: selectedTickPrice) { _, newTick in
            if let tick = newTick, tick > 0 {
                orderType = .limit
                hasUserEditedPrice = true
                priceText = CurrencyFormatter.formatDecimal(tick)
                if !hasUserEditedQuantity {
                    let defaultQty = computeDefaultBudgetQuantity(unitPrice: tick)
                    quantityText = CurrencyFormatter.formatDecimal(defaultQty)
                }
            }
        }
    }
    
    /// 비율 기반 수량 빠른 선택 버튼을 생성하는 헬퍼 메서드
    private func quickPresetButton(title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .scaledFont(size: 9.5, weight: .medium, scale: fontScale)
            .buttonStyle(.bordered)
            .controlSize(.mini)
    }
    
    /// 예수금 및 종목당 투입한도액의 작은 값을 기준으로 지정 비율만큼의 매수 가능 수량을 계산하는 헬퍼 메서드
    private func applyBuyRatioQuantity(_ ratio: Double) {
        let unitPrice = max(1, resolvedOrderPrice)
        let deposit = coordinator.accountSummary.depositAmount
        let budgetCap = coordinator.currentMaxBudgetPerSymbol
        let usable = min(deposit, budgetCap)
        let targetAmount = Int(Double(usable) * ratio)
        let qty = max(1, targetAmount / unitPrice)
        quantityText = CurrencyFormatter.formatDecimal(qty)
    }
    
    /// 수동 매수 또는 수동 매도 주문을 비동기로 전송하는 헬퍼 메서드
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
// [LiveSymbolMetricsPanelView.swift - 블럭 8/9]
/// 실시간 10단계 호가창(좌상단 매도잔량 · 우상단 기준가/시가/고가/저가 · 중앙 고정 칼럼 호가·배지 · 좌하단 체결 · 우하단 매수잔량) 전용 서브뷰
private struct OrderBook10LevelView: View {
    let metrics: SymbolLiveMetrics
    let basePrice: Int
    let openPrice: Int?
    let highPrice: Int?
    let lowPrice: Int?
    let regularClosePrice: Int?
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
            
            ZStack(alignment: .bottomTrailing) {
                VStack(spacing: 2) {
                    ForEach(asks) { level in
                        askRowView(level: level, maxVol: maxVol)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                onSelectPrice?(level.price)
                            }
                    }
                }
                
                HStack(spacing: 4) {
                    Spacer()
                        .frame(maxWidth: .infinity)
                    
                    Color.clear
                        .frame(width: 142 * fontScale, height: 1)
                    
                    topRightOHLCSummaryBox()
                        .frame(maxWidth: .infinity)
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
                Text("총매도 " + LiveSymbolMetricsPanelView.formatCurrency(metrics.totalAskVolume))
                    .foregroundColor(.blue)
                Spacer()
                Text(String(format: "잔량비 %.2f배", metrics.bidAskRatio))
                    .foregroundColor(metrics.bidAskRatio >= 1.0 ? .red : .blue)
                Spacer()
                Text("총매수 " + LiveSymbolMetricsPanelView.formatCurrency(metrics.totalBidVolume))
                    .foregroundColor(.red)
            }
            .scaledFont(size: 9, weight: .bold, design: .monospaced, scale: fontScale)
            .padding(.top, 3)
        }
        .padding(7)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .windowBackgroundColor).opacity(0.65)))
    }
    
    /// 매도 10호가 우측(매수잔량 아래) 빈 영역에 기준가·시가·고가·저가를 표시하는 요약 박스 뷰
    private func topRightOHLCSummaryBox() -> some View {
        VStack(spacing: 2.5) {
            ohlcSummaryRow(label: "기준가", price: basePrice > 0 ? basePrice : nil, fixedColor: .secondary)
            ohlcSummaryRow(label: "시가", price: openPrice, fixedColor: nil)
            ohlcSummaryRow(label: "고가", price: highPrice, fixedColor: nil)
            ohlcSummaryRow(label: "저가", price: lowPrice, fixedColor: nil)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.06)))
    }
    
    /// 기준가·시가·고가·저가 개별 행을 렌더링하며 클릭 시 수동 주문 단가로 전달하는 헬퍼 뷰
    private func ohlcSummaryRow(label: String, price: Int?, fixedColor: Color?) -> some View {
        let resolvedColor: Color = {
            if let fixed = fixedColor { return fixed }
            guard let p = price, p > 0 else { return .secondary }
            return priceColor(for: p, fallback: .primary)
        }()
        let valueText = (price ?? 0) > 0 ? LiveSymbolMetricsPanelView.formatCurrency(price!) : "-"
        
        return HStack(spacing: 2) {
            Text(label)
                .scaledFont(size: 8.5, weight: .medium, scale: fontScale)
                .foregroundColor(.secondary)
                .lineLimit(1)
            
            Spacer(minLength: 2)
            
            Text(valueText)
                .scaledFont(size: 9, weight: .bold, design: .monospaced, scale: fontScale)
                .foregroundColor(resolvedColor)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if let p = price, p > 0 {
                onSelectPrice?(p)
            }
        }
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
    // [LiveSymbolMetricsPanelView.swift - 블럭 9/9]
    /// 주가 가격대별 한국거래소(KRX) 표준 호가 단위를 반환하는 헬퍼 메서드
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
    
    /// 매도·매수 10호가 전체 잔량 중 막대 그래프 비율 기준이 되는 최대 잔량을 계산하는 헬퍼 메서드
    private func computeMaxVolume(asks: [OrderBookLevel], bids: [OrderBookLevel]) -> Int {
        var peak = 1
        for item in asks where item.volume > peak { peak = item.volume }
        for item in bids where item.volume > peak { peak = item.volume }
        return peak
    }
    
    /// 기준가(전일종가) 대비 호가 가격의 상승(빨강)·하락(파랑)·보합 색상을 결정하는 헬퍼 메서드
    private func priceColor(for price: Int, fallback: Color) -> Color {
        guard basePrice > 0 else { return fallback }
        if price > basePrice { return .red }
        if price < basePrice { return .blue }
        return .primary
    }
    
    /// 기준가 대비 호가 가격의 등락률(%) 문자열을 포맷팅하는 헬퍼 메서드
    private func formattedTickChangeRate(for price: Int) -> String {
        guard basePrice > 0 else { return "0.00%" }
        let rate = (Double(price - basePrice) / Double(basePrice)) * 100.0
        if abs(rate) < 0.005 { return "0.00%" }
        return String(format: "%+.2f%%", rate)
    }
    
    /// 호가창 중앙 컬럼의 호가 가격, 등락률 및 정확한 호가단위에 매칭된 '시'·'고'·'저'·'종' 배지를 고정 슬롯으로 정렬하는 셀 뷰
    private func centerPriceAndRateCell(price: Int, fallbackColor: Color) -> some View {
        let pColor = priceColor(for: price, fallback: fallbackColor)
        let isCurrent = price == metrics.currentPrice
        let isOpen = (openPrice == price)
        let isHigh = (highPrice == price)
        let isLow = (lowPrice == price)
        let isRegularClose = (regularClosePrice == price)
        
        return HStack(spacing: 2) {
            Text(LiveSymbolMetricsPanelView.formatCurrency(price))
                .scaledFont(size: 10, weight: .bold, design: .monospaced, scale: fontScale)
                .foregroundColor(pColor)
                .lineLimit(1)
                .frame(width: 58 * fontScale, alignment: .trailing)
            
            Text(formattedTickChangeRate(for: price))
                .scaledFont(size: 8.5, weight: .medium, design: .monospaced, scale: fontScale)
                .foregroundColor(pColor.opacity(0.9))
                .lineLimit(1)
                .frame(width: 44 * fontScale, alignment: .trailing)
            
            HStack(spacing: 1) {
                if isOpen {
                    ohlcBadgeView(label: "시", color: .green)
                }
                if isHigh {
                    ohlcBadgeView(label: "고", color: .red)
                }
                if isLow {
                    ohlcBadgeView(label: "저", color: .blue)
                }
                if isRegularClose {
                    ohlcBadgeView(label: "종", color: .orange)
                }
            }
            .frame(width: 28 * fontScale, alignment: .leading)
        }
        .padding(.horizontal, 3)
        .frame(width: 142 * fontScale, alignment: .center)
        .background(
            RoundedRectangle(cornerRadius: 3)
                .stroke(isCurrent ? Color.accentColor : Color.clear, lineWidth: 1)
        )
    }
    
    /// 개별 시('시')·고('고')·저('저')·종('종') 배지 알약을 생성하는 헬퍼 뷰
    private func ohlcBadgeView(label: String, color: Color) -> some View {
        Text(label)
            .scaledFont(size: 7.5, weight: .bold, scale: fontScale)
            .padding(.horizontal, 2.5)
            .padding(.vertical, 0.5)
            .background(RoundedRectangle(cornerRadius: 2.5).fill(color.opacity(0.22)))
            .foregroundColor(color)
            .lineLimit(1)
    }
    
    /// 상단 매도 10호가 개별 행(좌측 매도잔량 막대 · 중앙 호가)을 렌더링하는 헬퍼 뷰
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
    
    /// 하단 매수 10호가 개별 행(좌측 최근 체결가·체결량 · 중앙 호가 · 우측 매수잔량 막대)을 렌더링하는 헬퍼 뷰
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
