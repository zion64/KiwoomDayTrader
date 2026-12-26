// ============================================================================
// 파일명: TradingDashboardView.swift
// 생성일시: 2026-12-26 02:38:00
// 설명: 실시간 지표 · 캔들 차트 · 시스템 로그 · 종합시황정보 · 매매 일지 5개 관제 탭을 통합하는 메인 대시보드 모듈
// ============================================================================

import SwiftUI

/// 국내주식 데이 트레이딩 실시간 관제 메인 대시보드 뷰 구조체
struct TradingDashboardView: View {
    private enum BottomPaneTab: String, CaseIterable {
        case liveMetrics = "실시간 종목 지표"
        case candleChart = "실시간 캔들 차트"
        case liveLogs = "실시간 시스템 로그"
        case marketOverview = "종합시황정보"
        case tradeJournal = "매매 일지 & 성과 리포트"
    }
    
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var container: AppDependencyContainer
    @StateObject private var viewModel: TradingDashboardViewModel
    @State private var showApiSettingsSheet: Bool = false
    @State private var showSystemSettingsSheet: Bool = false
    @State private var selectedTab: BottomPaneTab = .liveMetrics
    @State private var activeExchangeTag: String = SystemSettingsStore.current.exchangeOption.rawValue
    
    init(
        container: AppDependencyContainer,
        coordinator: AutoTradingCoordinator,
        scheduler: MarketScheduler
    ) {
        self.container = container
        _viewModel = StateObject(wrappedValue: TradingDashboardViewModel(container: container))
    }
    
    var body: some View {
        VStack(spacing: 0) {
            DashboardHeaderBarView(
                container: container,
                viewModel: viewModel,
                coordinator: container.coordinator,
                scheduler: container.scheduler,
                showApiSettingsSheet: $showApiSettingsSheet,
                showSystemSettingsSheet: $showSystemSettingsSheet
            )
            .id(activeExchangeTag)
            Divider()
            
            HSplitView {
                StrategyConfigSidebarView(
                    viewModel: viewModel,
                    nameResolver: container.nameResolver,
                    isSimulationMode: container.isSimulationMode
                )
                .frame(minWidth: 340, maxWidth: 420)
                
                VStack(spacing: 0) {
                    AccountHoldingsPanelView(
                        coordinator: container.coordinator,
                        isCredentialsValid: container.currentCredentials.isValid || container.isSimulationMode
                    )
                    Divider()
                    bottomTabSwitcherBar
                    Divider()
                    
                    switch selectedTab {
                    case .liveMetrics:
                        LiveSymbolMetricsPanelView(
                            coordinator: container.coordinator,
                            nameResolver: container.nameResolver,
                            viewModel: viewModel
                        )
                    case .candleChart:
                        CandlestickChartView(
                            coordinator: container.coordinator,
                            nameResolver: container.nameResolver,
                            viewModel: viewModel
                        )
                    case .liveLogs:
                        TradingLogViewerView(
                            coordinator: container.coordinator,
                            nameResolver: container.nameResolver,
                            isSimulationMode: container.isSimulationMode
                        )
                    case .marketOverview:
                        MarketOverviewSidebarView(container: container)
                    case .tradeJournal:
                        TradeJournalViewerView(
                            coordinator: container.coordinator,
                            isSimulationMode: container.isSimulationMode
                        )
                    }
                }
                .frame(minWidth: 580)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task {
            if container.currentCredentials.isValid || container.isSimulationMode {
                await container.coordinator.startMarketStreaming(watchlist: viewModel.watchlist)
            }
        }
        .onDisappear {
            Task {
                await container.coordinator.stopTrading()
            }
        }
        .onChange(of: container.currentCredentials) { _, newCreds in
            if newCreds.isValid && !container.isSimulationMode {
                Task {
                    await container.coordinator.startMarketStreaming(watchlist: viewModel.watchlist)
                }
            }
        }
        .sheet(isPresented: $showApiSettingsSheet) {
            ApiSettingsSheetView(container: container)
        }
        .sheet(isPresented: $showSystemSettingsSheet) {
            SystemSettingsSheetView(container: container, viewModel: viewModel) {
                activeExchangeTag = SystemSettingsStore.current.exchangeOption.rawValue
                if container.currentCredentials.isValid && !container.isSimulationMode {
                    Task {
                        await container.coordinator.refreshAccountSummary()
                        await container.coordinator.warmupHistoricalCandles(for: viewModel.watchlist)
                    }
                }
            }
        }
        .confirmationDialog(
            "보유 중인 모든 종목을 즉시 시장가로 일괄 청산하시겠습니까?",
            isPresented: $viewModel.showLiquidateConfirm,
            titleVisibility: .visible
        ) {
            Button("전량 시장가 청산 실행", role: .destructive) {
                viewModel.liquidateAllPositions()
            }
            Button("취소", role: .cancel) {}
        }
    }
    
    private var bottomTabSwitcherBar: some View {
        HStack(spacing: 12) {
            Picker("하단 패널 선택", selection: $selectedTab) {
                Text("실시간 지표 (\(viewModel.watchlist.count))")
                    .tag(BottomPaneTab.liveMetrics)
                Text("캔들 차트")
                    .tag(BottomPaneTab.candleChart)
                Text("시스템 로그 (\(container.coordinator.logs.count))")
                    .tag(BottomPaneTab.liveLogs)
                Text("종합시황정보")
                    .tag(BottomPaneTab.marketOverview)
                Text("매매 일지 (\(container.coordinator.executionRecords.count)건)")
                    .tag(BottomPaneTab.tradeJournal)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 740)
            
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor))
    }
}

