// [블럭 1/3]
// ============================================================================
// 파일명: StrategyConfigSidebarView.swift
// 설명: '매매 전략 알고리즘' 우측 드롭다운 통합 및 모든 매수·매도 조건 라벨 좌측에 On/Off 스위치를 배치한 사이드바 모듈
// 변경이력:
// 1. 2026-12-26 15:02, 자금·리스크 통제 설정을 상단 헤더 바로 이관하고 감시 바스켓·프리셋·매매 전략 알고리즘에 집중한 사이드바 구현
// 2. 2026-12-27 15:45, 매매 전략 알고리즘 파라미터를 '매수 전략 (진입)' 탭과 '매도 전략 (청산)' 탭으로 분리 개편
// 3. 2026-12-27 16:08, '매매 전략 알고리즘' 우측 드롭다운 리스트 내부 하단에 '현재설정을 새로 저장' 및 '현재설정으로 변경' 메뉴 항목 통합
// 4. 2026-12-27 16:30, 모든 매수·매도 조건 항목에 개별 On/Off 토글 스위치를 추가하고 전략 엔진 실행에 즉시 반영
// 5. 2026-12-27 16:38, 모든 조건의 On/Off 토글 스위치를 각 조건 라벨의 좌측에 배치하도록 레이아웃 통일
// ============================================================================

import SwiftUI

/// 매매 전략 파라미터 탭 구분 열거형
private enum StrategyRuleTab: String, CaseIterable, Identifiable {
    case buyEntry = "📈 매수 전략 (진입)"
    case sellExit = "📉 매도 전략 (청산)"
    
    var id: String { rawValue }
}

/// 바스켓 관리 및 전략 파라미터 튜닝 사이드바 뷰 구조체
struct StrategyConfigSidebarView: View {
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var viewModel: TradingDashboardViewModel
    @ObservedObject var nameResolver: StockNameResolver
    let isSimulationMode: Bool
    
    @State private var selectedRuleTab: StrategyRuleTab = .buyEntry
    @State private var showNewPresetInput: Bool = false
    @State private var newPresetName: String = ""
    @State private var presetFeedbackMessage: String?
    
    private var currentPresetTitle: String {
        viewModel.savedPresets.first(where: { $0.id == viewModel.selectedPresetID })?.name ?? "프리셋 선택"
    }
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                WatchlistSearchSectionView(
                    viewModel: viewModel,
                    nameResolver: nameResolver
                )
                Divider()
                strategyTuningSection
            }
            .padding(20)
        }
    }
    
    private var strategyTuningSection: some View {
        let isDefault = viewModel.isDefaultPreset(id: viewModel.selectedPresetID)
        let isModified = viewModel.hasModifiedSelectedPreset
        
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text("매매 전략 알고리즘")
                    .scaledFont(size: 13.5, weight: .bold, scale: fontScale)
                    .lineLimit(1)
                    .fixedSize()
                
                Spacer(minLength: 4)
                
                Menu {
                    ForEach(viewModel.savedPresets) { preset in
                        Button {
                            viewModel.selectedPresetID = preset.id
                            viewModel.applyPreset(id: preset.id)
                            presetFeedbackMessage = nil
                        } label: {
                            if preset.id == viewModel.selectedPresetID {
                                Label(preset.name, systemImage: "checkmark")
                            } else {
                                Text(preset.name)
                            }
                        }
                    }
                    
                    Divider()
                    
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            showNewPresetInput = true
                            presetFeedbackMessage = nil
                        }
                    } label: {
                        Label("현재설정을 새로 저장", systemImage: "plus.circle")
                    }
                    
                    Button {
                        if let updatedName = viewModel.updateSelectedPresetWithCurrent() {
                            presetFeedbackMessage = "'\(updatedName)' 프리셋에 현재 설정이 덮어쓰기 저장되었습니다."
                            showNewPresetInput = false
                        }
                    } label: {
                        Label("현재설정으로 변경", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(isDefault || !isModified)
                } label: {
                    HStack(spacing: 4) {
                        Text(currentPresetTitle)
                            .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if isModified && !isDefault {
                            Text("*")
                                .scaledFont(size: 11, weight: .bold, scale: fontScale)
                                .foregroundColor(.orange)
                        }
                    }
                    .frame(maxWidth: 185 * fontScale, alignment: .leading)
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                
                if !isDefault {
                    Button {
                        viewModel.deletePreset(id: viewModel.selectedPresetID)
                        presetFeedbackMessage = "사용자 프리셋이 삭제되었습니다."
                    } label: {
                        Image(systemName: "trash")
                            .scaledFont(size: 10.5, scale: fontScale)
                            .foregroundColor(.red)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("선택한 사용자 프리셋 삭제")
                }
            }
            
            if showNewPresetInput {
                HStack(spacing: 6) {
                    TextField("새 프리셋 이름 입력 (예: 오전 돌파형)", text: $newPresetName)
                        .scaledFont(size: 11.5, scale: fontScale)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            commitSaveNewPreset()
                        }
                    
                    Button("저장") {
                        commitSaveNewPreset()
                    }
                    .scaledFont(size: 11, weight: .bold, scale: fontScale)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    
                    Button {
                        showNewPresetInput = false
                        newPresetName = ""
                    } label: {
                        Image(systemName: "xmark")
                            .scaledFont(size: 10, scale: fontScale)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            
            if let feedback = presetFeedbackMessage {
                Text(feedback)
                    .scaledFont(size: 10.5, weight: .medium, scale: fontScale)
                    .foregroundColor(.green)
            }
            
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
            
            Picker("매수·매도 조건 탭", selection: $selectedRuleTab) {
                ForEach(StrategyRuleTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            
            switch selectedRuleTab {
            case .buyEntry:
                buyEntryRulesSection
            case .sellExit:
                sellExitRulesSection
            }
            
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
    
    private func commitSaveNewPreset() {
        let trimmed = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        viewModel.saveCurrentAsPreset(name: trimmed)
        presetFeedbackMessage = "새 프리셋 '\(trimmed)' 저장 완료"
        newPresetName = ""
        showNewPresetInput = false
    }
    // [블럭 2/3]
        /// 📈 매수 전략 (신규 진입 AND 조건) 파라미터 섹션 — 라벨 좌측 On/Off 스위치 지원
        private var buyEntryRulesSection: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Text("신규 매수 진입 조건")
                        .scaledFont(size: 12.5, weight: .bold, scale: fontScale)
                        .foregroundColor(.red)
                    Spacer()
                    Text("활성화된(ON) 모든 조건 충족 시 매수")
                        .scaledFont(size: 10, scale: fontScale)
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
                    toggleableParameterCard(
                        title: "VWAP 상단 추격 매수 최대 이격도",
                        isEnabled: $viewModel.useVWAPChaseLimit,
                        valueText: String(format: "+%.2f %% 이하", viewModel.maxVWAPChasePercent),
                        value: $viewModel.maxVWAPChasePercent,
                        range: 0.50...5.00,
                        step: 0.25
                    )
                } else {
                    toggleableParameterCard(
                        title: "최소 매수/매도 호가잔량비",
                        isEnabled: $viewModel.useBidAskRatio,
                        valueText: String(format: "%.2f 배", viewModel.minBidAskRatio),
                        value: $viewModel.minBidAskRatio,
                        range: 0.5...5.0,
                        step: 0.1
                    )
                    
                    toggleableParameterCard(
                        title: "최근 60초 가격 방어율",
                        isEnabled: $viewModel.useDefenseScore,
                        valueText: String(format: "%.0f %%", viewModel.minDefenseScore * 100),
                        value: $viewModel.minDefenseScore,
                        range: 0.30...0.95,
                        step: 0.05
                    )
                }
                
                toggleableParameterCard(
                    title: "최근 15초 매수 체결강도",
                    isEnabled: $viewModel.useBuyPressure,
                    valueText: String(format: "%.0f %%", viewModel.minBuyPressure * 100),
                    value: $viewModel.minBuyPressure,
                    range: 0.30...0.95,
                    step: 0.05
                )
                
                toggleableParameterCard(
                    title: "허수 호가 취소 허용 한도 (5초)",
                    isEnabled: $viewModel.useBidCancellation,
                    valueText: String(format: "%.0f %% 이하", viewModel.maxBidCancellationRate * 100),
                    value: $viewModel.maxBidCancellationRate,
                    range: 0.05...0.60,
                    step: 0.05
                )
                
                VStack(alignment: .leading, spacing: 8) {
                    Text("매수 심리 과열 차단 필터 (0~100점)")
                        .scaledFont(size: 12, weight: .bold, scale: fontScale)
                    
                    HStack(spacing: 8) {
                        Toggle("", isOn: $viewModel.useSentimentOverheatBlock)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        
                        Text("극단적 FOMO 과열 상투 추격 방지")
                            .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                            .foregroundColor(viewModel.useSentimentOverheatBlock ? .primary : .secondary)
                        
                        Spacer()
                    }
                    
                    if viewModel.useSentimentOverheatBlock {
                        parameterSlider(
                            title: "신규 진입 허용 매매심리 상한",
                            valueText: "\(Int(viewModel.maxEntrySentimentScore.rounded())) 점 미만",
                            value: $viewModel.maxEntrySentimentScore,
                            range: 70...98,
                            step: 1
                        )
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            }
        }
    // [블럭 3/3]
        /// 📉 매도 전략 (익절 · 손절 · 선제 청산 OR 조건) 파라미터 섹션 — 라벨 좌측 On/Off 스위치 지원
        private var sellExitRulesSection: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Text("보유 종목 매도 청산 조건")
                        .scaledFont(size: 12.5, weight: .bold, scale: fontScale)
                        .foregroundColor(.blue)
                    Spacer()
                    Text("활성화된(ON) 조건 중 하나라도 도달 시 청산")
                        .scaledFont(size: 10, scale: fontScale)
                        .foregroundColor(.secondary)
                }
                
                // 트레일링 스탑 익절 조건 카드 (라벨 좌측 스위치 + 발동선·하락폭 슬라이더)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Toggle("", isOn: $viewModel.useTrailingProfit)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        
                        Text("트레일링 스탑 목표 익절")
                            .scaledFont(size: 12, weight: .bold, scale: fontScale)
                            .foregroundColor(viewModel.useTrailingProfit ? .primary : .secondary)
                        
                        Spacer()
                        
                        Text(viewModel.useTrailingProfit ? "ON" : "OFF")
                            .scaledFont(size: 9.5, weight: .bold, design: .monospaced, scale: fontScale)
                            .foregroundColor(viewModel.useTrailingProfit ? .accentColor : .secondary)
                    }
                    
                    if viewModel.useTrailingProfit {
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
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                
                toggleableParameterCard(
                    title: "손절 제한선",
                    isEnabled: $viewModel.useStopLoss,
                    valueText: String(format: "%.2f %%", viewModel.stopLossRate),
                    value: $viewModel.stopLossRate,
                    range: -5.0...(-0.2),
                    step: 0.1
                )
                
                if viewModel.selectedStrategyMode == .vwapBreakout {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Toggle("", isOn: $viewModel.useVWAPSupportExit)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                            
                            Text("VWAP 지지선(-0.15%) 이탈 시 즉시 청산")
                                .scaledFont(size: 11.5, weight: .bold, scale: fontScale)
                                .foregroundColor(viewModel.useVWAPSupportExit ? .primary : .secondary)
                            
                            Spacer()
                        }
                        
                        Text("VWAP 돌파 모드 전용: 보유 중 주가가 장중 VWAP 대비 -0.15% 이하로 밀리면 즉시 청산")
                            .scaledFont(size: 10, scale: fontScale)
                            .foregroundColor(.secondary)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.cyan.opacity(0.10)))
                }
                
                VStack(alignment: .leading, spacing: 8) {
                    Text("투매 심리 급락 선제 청산 (0~100점)")
                        .scaledFont(size: 12, weight: .bold, scale: fontScale)
                    
                    HStack(spacing: 8) {
                        Toggle("", isOn: $viewModel.useSentimentPanicExit)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        
                        Text("패닉 투매 심리 급락 시 선제 청산")
                            .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                            .foregroundColor(viewModel.useSentimentPanicExit ? .primary : .secondary)
                        
                        Spacer()
                    }
                    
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
                    HStack(alignment: .top, spacing: 8) {
                        Toggle("", isOn: $viewModel.useSellWallExit)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text("매도벽 급증 시 선제 청산 (공매도 방어)")
                                .scaledFont(size: 12, weight: .bold, scale: fontScale)
                                .foregroundColor(viewModel.useSellWallExit ? .primary : .secondary)
                            Text("보유 중 총 매도잔량이 매수잔량의 지정 배수 이상 급증하면 즉시 청산")
                                .scaledFont(size: 10, scale: fontScale)
                                .foregroundColor(.secondary)
                        }
                        
                        Spacer()
                    }
                    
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
            }
        }
        
        /// 개별 조건별 라벨 좌측 On/Off 스위치와 파라미터 슬라이더를 결합한 카드 뷰
        private func toggleableParameterCard(
            title: String,
            isEnabled: Binding<Bool>,
            valueText: String,
            value: Binding<Double>,
            range: ClosedRange<Double>,
            step: Double
        ) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Toggle("", isOn: isEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    
                    Text(title)
                        .scaledFont(size: 12, weight: .semibold, scale: fontScale)
                        .foregroundColor(isEnabled.wrappedValue ? .primary : .secondary)
                        .lineLimit(1)
                    
                    Spacer(minLength: 4)
                    
                    Text(isEnabled.wrappedValue ? valueText : "OFF")
                        .scaledFont(size: 11.5, weight: .bold, design: .monospaced, scale: fontScale)
                        .foregroundColor(isEnabled.wrappedValue ? .accentColor : .secondary)
                }
                
                if isEnabled.wrappedValue {
                    Slider(value: value, in: range, step: step)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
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
