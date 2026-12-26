// ============================================================================
// 파일명: StrategyConfigSidebarView.swift
// 생성일시: 2026-12-26 11:28:00
// 설명: 전략 프리셋 관리·매매 전략 알고리즘 및 이평선 각도 기준 분봉(1·3·5분봉) 선택 UI를 통합한 사이드바 모듈
// ============================================================================

import SwiftUI

/// 바스켓 관리 및 전략 파라미터 튜닝 사이드바 뷰 구조체
struct StrategyConfigSidebarView: View {
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var viewModel: TradingDashboardViewModel
    @ObservedObject var nameResolver: StockNameResolver
    let isSimulationMode: Bool
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                WatchlistSearchSectionView(
                    viewModel: viewModel,
                    nameResolver: nameResolver
                )
                Divider()
                budgetSection
                Divider()
                StrategyPresetSectionView(viewModel: viewModel)
                Divider()
                strategyTuningSection
            }
            .padding(20)
        }
    }
    
    private var budgetSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("자금 및 리스크 통제 설정")
                .scaledFont(size: 14, weight: .bold, scale: fontScale)
            
            HStack {
                Text("종목당 최대 투입금(원):")
                    .scaledFont(size: 13, scale: fontScale)
                TextField("1000000", text: $viewModel.maxBudgetText)
                    .scaledFont(size: 13, design: .monospaced, scale: fontScale)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
            }
            
            HStack {
                Text("일일 최대 손실 한도(원):")
                    .scaledFont(size: 13, scale: fontScale)
                    .foregroundColor(.red)
                TextField("300000", text: $viewModel.dailyLossLimitText)
                    .scaledFont(size: 13, design: .monospaced, scale: fontScale)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
            }
            
            Toggle(isOn: $viewModel.preventMarginTrading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("미수 매매 차단 (예수금 한도 내 주문)")
                        .scaledFont(size: 12, weight: .semibold, scale: fontScale)
                    Text(viewModel.preventMarginTrading ? "보유 현금 100% 범위 내에서만 매수 실행" : "계좌 증거금률에 따라 미수 레버리지 주문 허용")
                        .scaledFont(size: 10, scale: fontScale)
                        .foregroundColor(viewModel.preventMarginTrading ? .secondary : .orange)
                }
            }
            .toggleStyle(.switch)
            .padding(.vertical, 2)
            
            Button("자금 및 리스크 설정 즉시 반영") {
                viewModel.applyBudgetAndRiskConfiguration()
            }
            .scaledFont(size: 12, weight: .medium, scale: fontScale)
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity, alignment: .trailing)
            
            if isSimulationMode {
                Divider()
                HStack {
                    Text("가상 예수금 세팅(원):")
                        .scaledFont(size: 13, scale: fontScale)
                        .foregroundColor(.purple)
                    TextField("10000000", text: $viewModel.simulationDepositText)
                        .scaledFont(size: 13, design: .monospaced, scale: fontScale)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                }
                
                Button("가상 예수금 세팅 및 초기화") {
                    viewModel.applySimulationDeposit()
                }
                .scaledFont(size: 12, weight: .medium, scale: fontScale)
                .buttonStyle(.bordered)
                .tint(.purple)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }
    
    private var strategyTuningSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("매매 전략 알고리즘")
                    .scaledFont(size: 14, weight: .bold, scale: fontScale)
                
                Picker("전략 모드", selection: $viewModel.selectedStrategyMode) {
                    ForEach(TradingStrategyMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .onChange(of: viewModel.selectedStrategyMode) { _, _ in
                    viewModel.applyStrategyParameters()
                }
                
                Text(viewModel.selectedStrategyMode.summaryDescription)
                    .scaledFont(size: 11, scale: fontScale)
                    .foregroundColor(.secondary)
            }
            
            MovingAverageAngleConfigView(
                selectedTimeframe: $viewModel.selectedMATimeframe,
                useMA3: $viewModel.useMA3Angle,
                angleMA3: $viewModel.minAngleMA3,
                useMA5: $viewModel.useMA5Angle,
                angleMA5: $viewModel.minAngleMA5,
                useMA20: $viewModel.useMA20Angle,
                angleMA20: $viewModel.minAngleMA20
            )
            .onChange(of: viewModel.selectedMATimeframe) { _, _ in
                viewModel.applyStrategyParameters()
            }
            if viewModel.selectedStrategyMode == .vwapBreakout {
                parameterSlider(
                    title: "VWAP 상단 추격 매수 최대 이격도",
                    valueText: String(format: "+%.2f %% 이하", viewModel.maxVWAPChasePercent),
                    value: $viewModel.maxVWAPChasePercent,
                    range: 0.50...5.00,
                    step: 0.25
                )
            } else {
                parameterSlider(
                    title: "최소 매수/매도 호가잔량비",
                    valueText: String(format: "%.2f 배", viewModel.minBidAskRatio),
                    value: $viewModel.minBidAskRatio,
                    range: 0.5...5.0,
                    step: 0.1
                )
                
                parameterSlider(
                    title: "최근 60초 가격 방어율",
                    valueText: String(format: "%.0f %%", viewModel.minDefenseScore * 100),
                    value: $viewModel.minDefenseScore,
                    range: 0.30...0.95,
                    step: 0.05
                )
            }
            
            parameterSlider(
                title: "최근 15초 매수 체결강도",
                valueText: String(format: "%.0f %%", viewModel.minBuyPressure * 100),
                value: $viewModel.minBuyPressure,
                range: 0.30...0.95,
                step: 0.05
            )
            
            parameterSlider(
                title: "허수 호가 취소 허용 한도 (5초)",
                valueText: String(format: "%.0f %% 이하", viewModel.maxBidCancellationRate * 100),
                value: $viewModel.maxBidCancellationRate,
                range: 0.05...0.60,
                step: 0.05
            )
            
            parameterSlider(
                title: "목표 익절률 (트레일링 발동선)",
                valueText: String(format: "+%.2f %%", viewModel.targetProfitRate),
                value: $viewModel.targetProfitRate,
                range: 0.30...10.0,
                step: 0.1
            )
            
            parameterSlider(
                title: "트레일링 스탑 고점 대비 하락폭",
                valueText: String(format: "-%.2f %%", viewModel.trailingStopDropRate),
                value: $viewModel.trailingStopDropRate,
                range: 0.10...2.00,
                step: 0.05
            )
            
            parameterSlider(
                title: "손절 제한선",
                valueText: String(format: "%.2f %%", viewModel.stopLossRate),
                value: $viewModel.stopLossRate,
                range: -5.0...(-0.2),
                step: 0.1
            )
            
            VStack(alignment: .leading, spacing: 8) {
                Text("시장참여자 매매심리 필터 (0~100점)")
                    .scaledFont(size: 12, weight: .bold, scale: fontScale)
                
                Toggle(isOn: $viewModel.useSentimentOverheatBlock) {
                    Text("극단적 FOMO 과열 상투 추격 방지")
                        .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                }
                .toggleStyle(.switch)
                
                if viewModel.useSentimentOverheatBlock {
                    parameterSlider(
                        title: "신규 진입 허용 매매심리 상한",
                        valueText: "\(Int(viewModel.maxEntrySentimentScore.rounded())) 점 미만",
                        value: $viewModel.maxEntrySentimentScore,
                        range: 70...98,
                        step: 1
                    )
                }
                
                Divider()
                
                Toggle(isOn: $viewModel.useSentimentPanicExit) {
                    Text("패닉 투매 심리 급락 시 선제 청산")
                        .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                }
                .toggleStyle(.switch)
                
                if viewModel.useSentimentPanicExit {
                    parameterSlider(
                        title: "선제 청산 발동 매매심리 하한",
                        valueText: "\(Int(viewModel.minExitSentimentScore.rounded())) 점 이하",
                        value: $viewModel.minExitSentimentScore,
                        range: 5...40,
                        step: 1
                    )
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: $viewModel.useSellWallExit) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("매도벽 급증 시 선제 청산 (공매도 방어)")
                            .scaledFont(size: 12, weight: .bold, scale: fontScale)
                        Text("보유 중 총 매도잔량이 매수잔량의 지정 배수 이상 급증하면 즉시 청산")
                            .scaledFont(size: 10, scale: fontScale)
                            .foregroundColor(.secondary)
                    }
                }
                .toggleStyle(.switch)
                
                if viewModel.useSellWallExit {
                    parameterSlider(
                        title: "선제 청산 매도/매수 잔량 배수",
                        valueText: String(format: "%.1f 배 이상 (잔량비 %.2f배 이하)", viewModel.maxSellToBuyWallRatio, 1.0 / viewModel.maxSellToBuyWallRatio),
                        value: $viewModel.maxSellToBuyWallRatio,
                        range: 1.5...5.0,
                        step: 0.1
                    )
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            
            Button {
                viewModel.applyStrategyParameters()
            } label: {
                Label("튜닝 파라미터 전략 엔진에 즉시 적용", systemImage: "arrow.triangle.2.circlepath")
                    .scaledFont(size: 13, weight: .semibold, scale: fontScale)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
    }
    
    private func parameterSlider(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .scaledFont(size: 12, scale: fontScale)
                Spacer()
                Text(valueText)
                    .scaledFont(size: 12, weight: .bold, design: .monospaced, scale: fontScale)
                    .foregroundColor(.accentColor)
            }
            Slider(value: value, in: range, step: step)
        }
    }
}
