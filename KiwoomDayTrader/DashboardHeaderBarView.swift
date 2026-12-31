// [DashboardHeaderBarView.swift - 블럭 1/8]
// ============================================================================
// 파일명: DashboardHeaderBarView.swift
// 설명: 2단 시황 바 고정 너비 적용, 상단 상태·매매·운용모드 배지, 디버깅 온/오프 스위치 및 전량 청산 즉시 실행 헤더 모듈
// 변경이력:
// 1. 2026-12-26 16:48, 2단 시황 바의 개별 지수 항목 고정 너비를 218pt로 확장해 소수점 지수 잘림 방지
// 2. 2026-12-26 18:00, 매매 상태(가동중/대기) 및 운용 모드(실전투자/모의투자/시뮬레이션) 배지 UI 시인성 개선
// 3. 2026-12-27 18:24, '전량 청산' 버튼 클릭 시 확인 팝업 없이 즉시 일괄 시장가 청산을 실행하도록 변경
// 4. 2026-12-28 23:36, 하단 패널 높이 변화와 무관하게 1단 컨트롤 행과 2단 시황 바가 세로로 잘리지 않도록 fixedSize(vertical: true) 고정
// 5. 2026-12-31 09:30, 시뮬레이션 모드 스위치 좌측에 '디버깅' 온/오프 스위치(debugModeSwitch) 추가 및 SystemSettingsStore 영구 동기화 연동
// ============================================================================

import SwiftUI

/// 대시보드 최상단 상태 표시, 자금·리스크 인라인 설정 및 고정폭 2단 시황 전용 바 헤더 뷰 구조체
struct DashboardHeaderBarView: View {
    @Environment(\.appFontScale) private var fontScale
    @AppStorage("appFontScale") private var storedFontScale: Double = 1.0
    @ObservedObject var container: AppDependencyContainer
    @ObservedObject var viewModel: TradingDashboardViewModel
    @ObservedObject var coordinator: AutoTradingCoordinator
    @ObservedObject var scheduler: MarketScheduler
    @ObservedObject var indexService: MarketOverviewIndexService
    @Binding var showApiSettingsSheet: Bool
    @Binding var showSystemSettingsSheet: Bool
    
    @State private var isDebugModeEnabled: Bool = SystemSettingsStore.current.enableDebugMode
    
    var body: some View {
        VStack(spacing: 0) {
            primaryControlRow
            
            Divider()
            
            secondaryMarketTickerRow
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .controlBackgroundColor))
        .onAppear {
            isDebugModeEnabled = SystemSettingsStore.current.enableDebugMode
            formatAllCurrencyInputs()
        }
        .onChange(of: viewModel.selectedPresetID) { _, _ in
            formatAllCurrencyInputs()
        }
        .onChange(of: showSystemSettingsSheet) { _, isPresented in
            if !isPresented {
                isDebugModeEnabled = SystemSettingsStore.current.enableDebugMode
            }
        }
    }
    // [DashboardHeaderBarView.swift - 블럭 2/8]
    /// 1단: 시장 운영 상태 · 자금/리스크 인라인 설정 · 디버깅/시뮬레이션 스위치 및 매매 제어 버튼 고정 행
    private var primaryControlRow: some View {
        HStack(spacing: 10) {
            statusBadgeGroup
            
            Spacer(minLength: 6)
            
            inlineBudgetAndRiskBar
            
            Spacer(minLength: 6)
            
            fontScaleControlGroup
            Divider().frame(height: 20)
            debugModeSwitch
            simulationModeSwitch
            actionButtonGroup
            Divider().frame(height: 20)
            
            Button {
                showApiSettingsSheet = true
            } label: {
                Label("API 설정", systemImage: "key.fill")
                    .scaledFont(size: 11, weight: .medium, scale: fontScale)
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .fixedSize()
            
            Button {
                showSystemSettingsSheet = true
            } label: {
                Label("시스템 설정", systemImage: "slider.horizontal.3")
                    .scaledFont(size: 11, weight: .medium, scale: fontScale)
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
    
    /// 2단: 충분한 고정 너비(218pt)를 확보한 코스피·코스닥 국면 배지 및 6대 핵심 지수 시황 행
    private var secondaryMarketTickerRow: some View {
        let avgSentiment = averageBasketSentimentScore()
        let kospiRegime = indexService.evaluateMarketRegime(marketId: "KOSPI", basketAverageSentiment: avgSentiment)
        let kosdaqRegime = indexService.evaluateMarketRegime(marketId: "KOSDAQ", basketAverageSentiment: avgSentiment)
        
        return HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .scaledFont(size: 10, weight: .bold, scale: fontScale)
                    .foregroundColor(.accentColor)
                Text("시황국면")
                    .scaledFont(size: 10.5, weight: .bold, scale: fontScale)
                    .foregroundColor(.secondary)
            }
            .frame(width: 62 * fontScale, alignment: .leading)
            
            headerMarketRegimePill(label: "코스피", result: kospiRegime)
            headerMarketRegimePill(label: "코스닥", result: kosdaqRegime)
            // [DashboardHeaderBarView.swift - 블럭 3/8]
            Divider().frame(height: 14)
            
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(indexService.indices) { quote in
                        compactIndexTickerItem(quote: quote)
                    }
                }
            }
            .frame(height: 24 * fontScale)
            
            Spacer(minLength: 4)
            
            Text(indexService.lastUpdated.map { formatTickerTime($0) } ?? "--:--:--")
                .scaledFont(size: 10, design: .monospaced, scale: fontScale)
                .foregroundColor(.secondary)
                .frame(width: 56 * fontScale, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.45))
    }
    
    private func compactIndexTickerItem(quote: MarketIndexQuote) -> some View {
        let isUp = quote.change > 0
        let isDown = quote.change < 0
        let color: Color = isUp ? .red : (isDown ? .blue : .secondary)
        let arrow = isUp ? "▲" : (isDown ? "▼" : "-")
        let shortName = shortIndexDisplayName(for: quote.id, fallback: quote.name)
        
        return HStack(spacing: 5) {
            Text(shortName)
                .scaledFont(size: 10.5, weight: .semibold, scale: fontScale)
                .foregroundColor(.secondary)
                .lineLimit(1)
                .fixedSize()
            
            Spacer(minLength: 2)
            
            if quote.price > 0 {
                Text(quote.formattedPrice)
                    .scaledFont(size: 10.5, weight: .bold, design: .monospaced, scale: fontScale)
                    .foregroundColor(color)
                    .lineLimit(1)
                    .fixedSize()
                
                Text(String(format: "%@%+.2f%%", arrow, quote.changePercent))
                    .scaledFont(size: 10, weight: .semibold, design: .monospaced, scale: fontScale)
                    .foregroundColor(color)
                    .frame(width: 58 * fontScale, alignment: .trailing)
                    .lineLimit(1)
            } else {
                Text("조회중")
                    .scaledFont(size: 10, design: .monospaced, scale: fontScale)
                    .foregroundColor(.secondary)
                    .frame(width: 110 * fontScale, alignment: .trailing)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2.5)
        .frame(width: 218 * fontScale)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.07)))
    }
    // [DashboardHeaderBarView.swift - 블럭 4/8]
    private func shortIndexDisplayName(for id: String, fallback: String) -> String {
        switch id {
        case "KOSPI": return "코스피"
        case "KOSDAQ": return "코스닥"
        case "KPI200": return "코스피200"
        case "NQ_FUT": return "나스닥선물"
        case "IXIC": return "나스닥"
        case "SOX": return "반도체(SOX)"
        default: return fallback
        }
    }
    
    private func formatTickerTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        return formatter.string(from: date)
    }
    
    private func formatAllCurrencyInputs() {
        viewModel.maxBudgetText = CurrencyFormatter.formatNumericString(viewModel.maxBudgetText)
        viewModel.dailyLossLimitText = CurrencyFormatter.formatNumericString(viewModel.dailyLossLimitText)
        viewModel.simulationDepositText = CurrencyFormatter.formatNumericString(viewModel.simulationDepositText)
    }
    
    private var inlineBudgetAndRiskBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Text("종목당 투입한도액:")
                    .scaledFont(size: 10.5, weight: .semibold, scale: fontScale)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                
                TextField("1,000,000", text: $viewModel.maxBudgetText)
                    .scaledFont(size: 11, weight: .bold, design: .monospaced, scale: fontScale)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 92 * fontScale)
                    .onChange(of: viewModel.maxBudgetText) { _, newValue in
                        let formatted = CurrencyFormatter.formatNumericString(newValue)
                        if formatted != newValue {
                            viewModel.maxBudgetText = formatted
                        }
                    }
                    .onSubmit {
                        viewModel.applyBudgetAndRiskConfiguration()
                    }
            }
            // [DashboardHeaderBarView.swift - 블럭 5/8]
            HStack(spacing: 4) {
                Text("일일 손실한도:")
                    .scaledFont(size: 10.5, weight: .semibold, scale: fontScale)
                    .foregroundColor(.red)
                    .lineLimit(1)
                
                TextField("300,000", text: $viewModel.dailyLossLimitText)
                    .scaledFont(size: 11, weight: .bold, design: .monospaced, scale: fontScale)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 86 * fontScale)
                    .onChange(of: viewModel.dailyLossLimitText) { _, newValue in
                        let formatted = CurrencyFormatter.formatNumericString(newValue)
                        if formatted != newValue {
                            viewModel.dailyLossLimitText = formatted
                        }
                    }
                    .onSubmit {
                        viewModel.applyBudgetAndRiskConfiguration()
                    }
            }
            
            Toggle(isOn: $viewModel.preventMarginTrading) {
                Text("미수차단")
                    .scaledFont(size: 10.5, weight: .semibold, scale: fontScale)
                    .foregroundColor(viewModel.preventMarginTrading ? .primary : .orange)
                    .lineLimit(1)
            }
            .toggleStyle(.checkbox)
            .help(viewModel.preventMarginTrading ? "보유 현금 100% 범위 내에서만 매수 실행" : "계좌 증거금률에 따라 미수 레버리지 주문 허용")
            .onChange(of: viewModel.preventMarginTrading) { _, _ in
                viewModel.applyBudgetAndRiskConfiguration()
            }
            
            Button("적용") {
                viewModel.applyBudgetAndRiskConfiguration()
            }
            .scaledFont(size: 10.5, weight: .semibold, scale: fontScale)
            .buttonStyle(.bordered)
            .controlSize(.small)
            
            if container.isSimulationMode {
                Divider().frame(height: 16)
                
                HStack(spacing: 4) {
                    Text("가상예수금:")
                        .scaledFont(size: 10.5, weight: .semibold, scale: fontScale)
                        .foregroundColor(.purple)
                        .lineLimit(1)
                    
                    TextField("10,000,000", text: $viewModel.simulationDepositText)
                        .scaledFont(size: 11, weight: .bold, design: .monospaced, scale: fontScale)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 98 * fontScale)
                        .onChange(of: viewModel.simulationDepositText) { _, newValue in
                            let formatted = CurrencyFormatter.formatNumericString(newValue)
                            if formatted != newValue {
                                viewModel.simulationDepositText = formatted
                            }
                        }
                        .onSubmit {
                            viewModel.applySimulationDeposit()
                        }
                    
                    Button("세팅") {
                        viewModel.applySimulationDeposit()
                    }
                    .scaledFont(size: 10.5, weight: .semibold, scale: fontScale)
                    .buttonStyle(.bordered)
                    .tint(.purple)
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.6))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
        )
        .fixedSize()
    }
    
    // [DashboardHeaderBarView.swift - 블럭 6/8]
    private var statusBadgeGroup: some View {
        let exchange = SystemSettingsStore.current.exchangeOption
        let isStreaming = coordinator.isStreaming
        let isTrading = coordinator.isAutoTradingEnabled
        
        return HStack(spacing: 6) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 9, height: 9)
            
            Text("시장: \(scheduler.currentStatus.rawValue)")
                .scaledFont(size: 12, weight: .semibold, scale: fontScale)
                .lineLimit(1)
                .fixedSize()
            
            if let holiday = scheduler.holidayReason {
                Text("(\(holiday))")
                    .scaledFont(size: 11, weight: .bold, scale: fontScale)
                    .foregroundColor(.orange)
                    .lineLimit(1)
                    .fixedSize()
            }
            
            Text(exchange.rawValue)
                .scaledFont(size: 10.5, weight: .bold, design: .monospaced, scale: fontScale)
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.16)))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.accentColor.opacity(0.35), lineWidth: 1))
                .foregroundColor(.accentColor)
                .fixedSize()
            
            HStack(spacing: 4) {
                Circle()
                    .fill(isStreaming ? Color.blue : Color.gray.opacity(0.6))
                    .frame(width: 6, height: 6)
                Text(isStreaming ? "시세:수신중" : "시세:중지")
                    .scaledFont(size: 10.5, weight: .bold, scale: fontScale)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(isStreaming ? Color.blue.opacity(0.15) : Color.secondary.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(isStreaming ? Color.blue.opacity(0.40) : Color.secondary.opacity(0.25), lineWidth: 1)
            )
            .foregroundColor(isStreaming ? .blue : .secondary)
            .fixedSize()
            
            HStack(spacing: 4) {
                Image(systemName: isTrading ? "bolt.fill" : "pause.fill")
                    .scaledFont(size: 9, weight: .bold, scale: fontScale)
                Text(isTrading ? "매매:가동중" : "매매:대기")
                    .scaledFont(size: 10.5, weight: .bold, scale: fontScale)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(isTrading ? Color.green.opacity(0.18) : Color.orange.opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(isTrading ? Color.green.opacity(0.48) : Color.orange.opacity(0.35), lineWidth: 1)
            )
            .foregroundColor(isTrading ? .green : .orange)
            .fixedSize()
            
            tradingEnvironmentBadge
        }
    }
    
    // [DashboardHeaderBarView.swift - 블럭 7/8]
    @ViewBuilder
    private var tradingEnvironmentBadge: some View {
        if container.isSimulationMode {
            Label("시뮬레이션", systemImage: "play.laptopcomputer")
                .scaledFont(size: 10.5, weight: .bold, scale: fontScale)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(Color.purple.opacity(0.18)))
                .overlay(Capsule().stroke(Color.purple.opacity(0.45), lineWidth: 1))
                .foregroundColor(.purple)
                .fixedSize()
        } else if container.currentCredentials.isValid {
            let isMock = container.currentCredentials.isMockTrading
            Label(isMock ? "모의투자" : "실전투자", systemImage: isMock ? "testtube.2" : "flame.fill")
                .scaledFont(size: 10.5, weight: .bold, scale: fontScale)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(
                    Capsule().fill(isMock ? Color.blue.opacity(0.18) : Color.red.opacity(0.88))
                )
                .overlay(
                    Capsule().stroke(isMock ? Color.blue.opacity(0.45) : Color.red, lineWidth: 1)
                )
                .foregroundColor(isMock ? .blue : .white)
                .fixedSize()
        } else {
            Label("API 미설정", systemImage: "exclamationmark.circle.fill")
                .scaledFont(size: 10.5, weight: .bold, scale: fontScale)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(Color.orange.opacity(0.18)))
                .overlay(Capsule().stroke(Color.orange.opacity(0.45), lineWidth: 1))
                .foregroundColor(.orange)
                .fixedSize()
        }
    }
    
    private func headerMarketRegimePill(
        label: String,
        result: (phase: MarketRegimePhase, changePercent: Double, isReady: Bool)
    ) -> some View {
        let color = result.isReady ? result.phase.badgeColor : .secondary
        let text = result.isReady
        ? String(format: "%@:%@(%+.2f%%)", label, result.phase.rawValue, result.changePercent)
        : "\(label):조회대기"
        
        return Text(text)
            .scaledFont(size: 10.5, weight: .bold, design: .monospaced, scale: fontScale)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .frame(width: 162 * fontScale, alignment: .center)
            .background(Capsule().fill(color.opacity(0.16)))
            .foregroundColor(color)
            .lineLimit(1)
    }
    
    private func averageBasketSentimentScore() -> Int? {
        let scores = coordinator.liveMetricsMap.values.map { $0.sentimentScore }
        guard !scores.isEmpty else { return nil }
        return scores.reduce(0, +) / scores.count
    }
    
    private var fontScaleControlGroup: some View {
        HStack(spacing: 4) {
            Button {
                storedFontScale = max(0.85, (storedFontScale - 0.1).roundedToTenth())
            } label: {
                Image(systemName: "textformat.size.smaller")
                    .scaledFont(size: 11, scale: fontScale)
            }
            .buttonStyle(.bordered)
            .help("글자 작게 (⌘-)")
            
            Text("\(Int((storedFontScale * 100).rounded()))%")
                .scaledFont(size: 11, weight: .semibold, design: .monospaced, scale: fontScale)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 42)
            
            Button {
                storedFontScale = min(1.50, (storedFontScale + 0.1).roundedToTenth())
            } label: {
                Image(systemName: "textformat.size.larger")
                    .scaledFont(size: 11, scale: fontScale)
            }
            .buttonStyle(.bordered)
            .help("글자 크게 (⌘+)")
        }
        .fixedSize()
    }
    
    // [DashboardHeaderBarView.swift - 블럭 8/8]
    private var debugSwitchBinding: Binding<Bool> {
        Binding(
            get: { isDebugModeEnabled },
            set: { nextState in
                guard nextState != isDebugModeEnabled else { return }
                isDebugModeEnabled = nextState
                SystemSettingsStore.setDebugModeEnabled(nextState)
            }
        )
    }
    
    /// 시뮬레이션 모드 좌측에 배치되는 디버깅 온/오프 스위치 뷰
    private var debugModeSwitch: some View {
        HStack(spacing: 5) {
            Text("디버깅")
                .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                .foregroundColor(isDebugModeEnabled ? .orange : .secondary)
                .lineLimit(1)
            
            Toggle("디버깅", isOn: debugSwitchBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(.orange)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isDebugModeEnabled ? Color.orange.opacity(0.12) : Color.secondary.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(isDebugModeEnabled ? Color.orange.opacity(0.38) : Color.secondary.opacity(0.20), lineWidth: 1)
        )
        .help(isDebugModeEnabled ? "디버깅 모드 활성화됨 (상세 로깅 대상 추후 확장)" : "디버깅 모드 비활성화됨")
        .fixedSize()
    }
    
    private var simulationSwitchBinding: Binding<Bool> {
        Binding(
            get: { container.isSimulationMode },
            set: { nextState in
                guard nextState != container.isSimulationMode else { return }
                Task {
                    await container.toggleSimulationMode(nextState)
                    if nextState || container.currentCredentials.isValid {
                        await container.coordinator.startMarketStreaming(watchlist: viewModel.watchlist)
                    }
                }
            }
        )
    }
    
    private var simulationModeSwitch: some View {
        HStack(spacing: 5) {
            Text("시뮬레이션 모드")
                .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                .foregroundColor(container.isSimulationMode ? .purple : .secondary)
                .lineLimit(1)
            
            Toggle("시뮬레이션 모드", isOn: simulationSwitchBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(.purple)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(container.isSimulationMode ? Color.purple.opacity(0.12) : Color.secondary.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(container.isSimulationMode ? Color.purple.opacity(0.38) : Color.secondary.opacity(0.20), lineWidth: 1)
        )
        .fixedSize()
    }
    
    private var streamingSwitchBinding: Binding<Bool> {
        Binding(
            get: { coordinator.isStreaming },
            set: { newValue in
                guard newValue != coordinator.isStreaming else { return }
                viewModel.toggleMarketStreaming()
            }
        )
    }
    
    private var actionButtonGroup: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Text("실시간 시세수신")
                    .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                    .foregroundColor(coordinator.isStreaming ? .blue : .secondary)
                    .lineLimit(1)
                
                Toggle("실시간 시세수신", isOn: streamingSwitchBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(.blue)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(coordinator.isStreaming ? Color.blue.opacity(0.10) : Color.secondary.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(coordinator.isStreaming ? Color.blue.opacity(0.35) : Color.secondary.opacity(0.20), lineWidth: 1)
            )
            .disabled(!container.currentCredentials.isValid && !container.isSimulationMode)
            .fixedSize()
            
            Button {
                viewModel.toggleAutoTrading()
            } label: {
                Label(
                    coordinator.isAutoTradingEnabled ? "자동매매 종료" : "자동매매 시작",
                    systemImage: coordinator.isAutoTradingEnabled ? "stop.fill" : "play.fill"
                )
                .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                .lineLimit(1)
            }
            .buttonStyle(.borderedProminent)
            .tint(coordinator.isAutoTradingEnabled ? .red : .green)
            .disabled(!container.currentCredentials.isValid && !container.isSimulationMode)
            .fixedSize()
            
            Button {
                viewModel.liquidateAllPositions()
            } label: {
                Label("전량 청산", systemImage: "bolt.slash.fill")
                    .scaledFont(size: 11, weight: .medium, scale: fontScale)
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .tint(.orange)
            .disabled(!container.currentCredentials.isValid && !container.isSimulationMode)
            .fixedSize()
            
            Button {
                viewModel.triggerEmergencyStop()
            } label: {
                Label("KILL SWITCH", systemImage: "exclamationmark.octagon.fill")
                    .scaledFont(size: 11, weight: .bold, scale: fontScale)
                    .lineLimit(1)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .fixedSize()
        }
    }
    
    private var statusDotColor: Color {
        switch scheduler.currentStatus {
        case .activeTrading: return .green
        case .holidayClosed: return .orange
        default: return .gray
        }
    }
}

private extension Double {
    func roundedToTenth() -> Double {
        return (self * 10).rounded() / 10
    }
}

