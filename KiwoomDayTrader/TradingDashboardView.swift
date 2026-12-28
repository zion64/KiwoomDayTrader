// [블럭 1/1]
// ============================================================================
// 파일명: TradingDashboardView.swift
// 설명: 상단 2단 헤더 고정 우선순위 및 HSplitView 가변 영역 레이아웃 안정화를 적용한 메인 대시보드 모듈
// 변경이력:
// 1. 2026-12-26 15:52, MarketOverviewIndexService를 상위 공유 상태로 통합하여 상단 헤더와 종합시황정보 탭 동기화
// 2. 2026-12-26 18:55, AutoTradingCoordinator에 indexService를 바인딩해 코스피·코스닥 급락 경계 시 신규 매수 자동 방어 연동
// 3. 2026-12-27 10:20, container.bindMarketIndexService(indexService) 연동을 통해 국내 지수 조회에 공유 토큰·유량제한·URL 로깅 적용
// 4. 2026-12-27 18:24, '전량 청산' 클릭 시 확인 대화상자 없이 즉시 일괄 시장가 청산이 실행되도록 confirmationDialog 제거
// 5. 2026-12-28 23:36, 좌측 바스켓 그룹 섹션 추가 시 상단 헤더가 위로 밀려 잘리는 현상 방지를 위해 HSplitView 높이 제약 및 레이아웃 우선순위 고정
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
    @StateObject private var indexService = MarketOverviewIndexService()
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
                indexService: indexService,
                showApiSettingsSheet: $showApiSettingsSheet,
                showSystemSettingsSheet: $showSystemSettingsSheet
            )
            .id(activeExchangeTag)
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(2)
            
            Divider()
            
            HSplitView {
                StrategyConfigSidebarView(
                    viewModel: viewModel,
                    nameResolver: container.nameResolver,
                    isSimulationMode: container.isSimulationMode
                )
                .frame(minWidth: 340, maxWidth: 420, maxHeight: .infinity)
                
                VStack(spacing: 0) {
                    AccountHoldingsPanelView(
                        coordinator: container.coordinator,
                        isCredentialsValid: container.currentCredentials.isValid || container.isSimulationMode
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    
                    Divider()
                    
                    bottomTabSwitcherBar
                        .fixedSize(horizontal: false, vertical: true)
                    
                    Divider()
                    
                    Group {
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
                            MarketOverviewSidebarView(
                                container: container,
                                indexService: indexService
                            )
                        case .tradeJournal:
                            TradeJournalViewerView(
                                coordinator: container.coordinator,
                                isSimulationMode: container.isSimulationMode
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(minWidth: 580, maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            container.bindMarketIndexService(indexService)
            container.coordinator.bindIndexService(indexService)
            indexService.startAutoRefresh()
        }
        .onDisappear {
            indexService.stopAutoRefresh()
            Task {
                await container.coordinator.stopTrading()
            }
        }
        .task {
            container.bindMarketIndexService(indexService)
            container.coordinator.bindIndexService(indexService)
            if container.currentCredentials.isValid || container.isSimulationMode {
                await container.coordinator.startMarketStreaming(watchlist: viewModel.watchlist)
            }
        }
        .onChange(of: container.currentCredentials) { _, newCreds in
            container.bindMarketIndexService(indexService)
            if newCreds.isValid && !container.isSimulationMode {
                Task {
                    await container.coordinator.startMarketStreaming(watchlist: viewModel.watchlist)
                }
            }
        }
        .onChange(of: container.isSimulationMode) { _, _ in
            container.bindMarketIndexService(indexService)
            container.coordinator.bindIndexService(indexService)
        }
        .sheet(isPresented: $showApiSettingsSheet) {
            ApiSettingsSheetView(container: container)
        }
        .sheet(isPresented: $showSystemSettingsSheet) {
            SystemSettingsSheetView(container: container, viewModel: viewModel) {
                activeExchangeTag = SystemSettingsStore.current.exchangeOption.rawValue
                container.bindMarketIndexService(indexService)
                if container.currentCredentials.isValid && !container.isSimulationMode {
                    Task {
                        await container.coordinator.refreshAccountSummary()
                        await container.coordinator.warmupHistoricalCandles(for: viewModel.watchlist)
                    }
                }
            }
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
