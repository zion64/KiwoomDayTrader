// [블럭 1/9]
// ============================================================================
// 파일명: StrategyConfigSidebarView.swift
// 설명: 최상단 총종목수·DB갱신 정렬, '[바스켓 변경]' 통합 편집 시트(분류·이름·섹터·전담전략·종목 검색/추가/제거) 및 '새 바스켓 만들기' 시트 모듈
// 변경이력:
// 1. 2026-12-26 15:02, 자금·리스크 통제 설정을 상단 헤더 바로 이관하고 감시 바스켓·프리셋·매매 전략 알고리즘에 집중한 사이드바 구현
// 2. 2026-12-27 15:45, 매매 전략 알고리즘 파라미터를 '매수 전략 (진입)' 탭과 '매도 전략 (청산)' 탭으로 분리 개편
// 3. 2026-12-27 16:08, '매매 전략 알고리즘' 우측 드롭다운 리스트 내부 하단에 '현재설정을 새로 저장' 및 '현재설정으로 변경' 메뉴 항목 통합
// 4. 2026-12-27 16:30, 모든 매수·매도 조건 항목에 개별 On/Off 토글 스위치를 추가하고 전략 엔진 실행에 즉시 반영
// 5. 2026-12-27 16:38, 모든 조건의 On/Off 토글 스위치를 각 조건 라벨의 좌측에 배치하도록 레이아웃 통일
// 6. 2026-12-28 23:18, 30건 로드맵 1단계: 바스켓 그룹 전환 드롭다운, 새 바스켓 추가(SECTOR/CUSTOM), 전담 전략 1:1 연결, 고정 바스켓 보호 및 종목 전체 비우기 UI 추가
// 7. 2026-12-28 23:45, '새 바스켓 만들기'를 독립 시트(Sheet) 팝업 창으로 분리하고 기존 바스켓 이름·섹터 변경 시트 추가
// 8. 2026-12-29 00:50, '매매전략 선택' 라벨 반영 및 '바스켓 변경' 창에 바스켓 분류·섹터·전담전략 프리셋 1:1 연결 항목 전체 통합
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
    
    @State private var showNewBasketSheet: Bool = false
    @State private var showEditBasketSheet: Bool = false
    @State private var basketFeedbackMessage: String?
    
    private var currentPresetTitle: String {
        viewModel.savedPresets.first(where: { $0.id == viewModel.selectedPresetID })?.name ?? "프리셋 선택"
    }
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                basketGroupManagerSection
                WatchlistSearchSectionView(
                    viewModel: viewModel,
                    nameResolver: nameResolver
                )
                Divider()
                strategyTuningSection
            }
            .padding(20)
        }
        .sheet(isPresented: $showNewBasketSheet) {
            NewBasketGroupSheetView(
                viewModel: viewModel,
                fontScale: fontScale
            ) { createdName in
                basketFeedbackMessage = "새 바스켓 '" + createdName + "' 생성 및 전담 전략 연결 완료"
            }
        }
        .sheet(isPresented: $showEditBasketSheet) {
            if let activeGroup = viewModel.activeBasketGroup {
                EditBasketGroupSheetView(
                    viewModel: viewModel,
                    nameResolver: nameResolver,
                    targetGroup: activeGroup,
                    fontScale: fontScale
                ) { updatedName in
                    basketFeedbackMessage = "'" + updatedName + "' 바스켓 설정 및 종목이 반영되었습니다."
                }
            }
        }
    }
    // [블럭 2/9]
    /// 감시 바스켓 그룹 상단 행(총종목수·DB갱신 우측 정렬) 및 바스켓 선택·[바스켓 변경]·[비우기] 버튼 섹션
    private var basketGroupManagerSection: some View {
        let activeGroup = viewModel.activeBasketGroup
        let isProtected = activeGroup?.isSystemProtected ?? true
        let activeName = activeGroup?.name ?? "오늘의 주도주 바스켓"
        let activeCount = viewModel.watchlist.count
        let totalCatalogCount = nameResolver.symbolToItemMap.count
        
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Text("감시 바스켓 그룹")
                    .scaledFont(size: 13.5, weight: .bold, scale: fontScale)
                    .lineLimit(1)
                    .fixedSize()
                
                if let g = activeGroup {
                    Text(g.basketType == .sector ? "업종·섹터" : "사용자정의")
                        .scaledFont(size: 9.5, weight: .bold, scale: fontScale)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(g.basketType == .sector ? Color.purple.opacity(0.18) : Color.accentColor.opacity(0.16))
                        )
                        .foregroundColor(g.basketType == .sector ? .purple : .accentColor)
                        .fixedSize()
                }
                
                Spacer(minLength: 4)
                
                Text(String(totalCatalogCount) + "종")
                    .scaledFont(size: 10, weight: .medium, design: .monospaced, scale: fontScale)
                    .foregroundColor(.secondary)
                    .fixedSize()
                
                Button {
                    Task {
                        await nameResolver.syncFullMarketCatalog(force: true)
                    }
                } label: {
                    HStack(spacing: 3) {
                        if nameResolver.isSyncingCatalog {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .scaledFont(size: 10, scale: fontScale)
                        }
                        Text(nameResolver.isSyncingCatalog ? "갱신중" : "DB 갱신")
                            .scaledFont(size: 10, weight: .semibold, scale: fontScale)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(nameResolver.isSyncingCatalog)
                .fixedSize()
                .help(
                    nameResolver.lastMasterSyncDate.map { "전 종목 마스터 강제 재동기화 (최종: " + $0 + ")" }
                    ?? "전 종목 마스터 서버에서 강제 재동기화"
                )
            }
            
            HStack(spacing: 5) {
                Menu {
                    ForEach(viewModel.basketGroups) { group in
                        Button {
                            viewModel.switchBasketGroup(id: group.id)
                            basketFeedbackMessage = nil
                        } label: {
                            let tag = group.isSystemProtected ? "[고정] " : (group.basketType == .sector ? "[섹터] " : "")
                            let title = tag + group.name + " (" + String(group.symbols.count) + "종목)"
                            if group.id == viewModel.activeBasketGroupID {
                                Label(title, systemImage: "checkmark")
                            } else {
                                Text(title)
                            }
                        }
                    }
                    
                    Divider()
                    
                    Button {
                        basketFeedbackMessage = nil
                        showNewBasketSheet = true
                    } label: {
                        Label("새 바스켓 만들기", systemImage: "folder.badge.plus")
                    }
                } label: {
                    HStack(spacing: 4) {
                        if isProtected {
                            Image(systemName: "lock.fill")
                                .scaledFont(size: 9.5, scale: fontScale)
                                .foregroundColor(.orange)
                        }
                        Text(activeName + " (" + String(activeCount) + ")")
                            .scaledFont(size: 11.5, weight: .bold, scale: fontScale)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                
                Button {
                    basketFeedbackMessage = nil
                    showEditBasketSheet = true
                } label: {
                    Text("바스켓 변경")
                        .scaledFont(size: 10.5, weight: .semibold, scale: fontScale)
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .help("현재 바스켓 분류·이름·섹터·전담전략 수정 및 종목 검색·추가")
                
                Button {
                    viewModel.clearActiveBasketSymbols()
                    basketFeedbackMessage = "'" + activeName + "' 바스켓의 모든 종목을 비웠습니다."
                } label: {
                    Text("비우기")
                        .scaledFont(size: 10.5, weight: .semibold, scale: fontScale)
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(activeCount == 0)
                .fixedSize()
                .help("현재 바스켓에 담긴 모든 종목 제거 (바스켓 그룹은 유지)")
                
                if !isProtected {
                    Button {
                        if viewModel.deleteActiveBasketGroup() {
                            basketFeedbackMessage = "사용자 바스켓이 삭제되었습니다."
                        }
                    } label: {
                        Image(systemName: "trash")
                            .scaledFont(size: 10.5, scale: fontScale)
                            .foregroundColor(.red)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .help("현재 사용자 바스켓 삭제")
                }
            }
            
            if let sector = activeGroup?.sectorName, !sector.isEmpty {
                HStack(spacing: 4) {
                    Text("섹터 분류:")
                        .scaledFont(size: 10, scale: fontScale)
                        .foregroundColor(.secondary)
                    Text(sector)
                        .scaledFont(size: 10, weight: .bold, scale: fontScale)
                        .foregroundColor(.purple)
                }
            }
            
            if let bFeedback = basketFeedbackMessage {
                Text(bFeedback)
                    .scaledFont(size: 10.5, weight: .medium, scale: fontScale)
                    .foregroundColor(.green)
            }
        }
    }
    // [블럭 3/9]
    private var strategyTuningSection: some View {
        let isDefault = viewModel.isDefaultPreset(id: viewModel.selectedPresetID)
        let isModified = viewModel.hasModifiedSelectedPreset
        
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text("매매전략 선택")
                    .scaledFont(size: 13.5, weight: .bold, scale: fontScale)
                    .lineLimit(1)
                    .fixedSize()
                
                Spacer(minLength: 4)
                
                Menu {
                    ForEach(viewModel.savedPresets) { preset in
                        Button {
                            viewModel.assignPresetToActiveBasket(presetID: preset.id)
                            presetFeedbackMessage = "바스켓 전담 전략이 '" + preset.name + "'(으)로 연결되었습니다."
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
                            presetFeedbackMessage = "'" + updatedName + "' 프리셋에 현재 설정이 덮어쓰기 저장되었습니다."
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
                    .frame(maxWidth: 195 * fontScale, alignment: .leading)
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
        presetFeedbackMessage = "새 프리셋 '" + trimmed + "' 저장 및 바스켓 연결 완료"
        newPresetName = ""
        showNewPresetInput = false
    }
    // [블럭 4/9]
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
            
            toggleableParameterCard(
                title: "3분봉 20이평(MA20) 상단 이격 한도",
                isEnabled: $viewModel.useAbove3MinMA20,
                valueText: String(format: "+%.1f %% 이하", viewModel.maxMA20DeviationPercent),
                value: $viewModel.maxMA20DeviationPercent,
                range: 0.8...5.0,
                step: 0.1
            )
            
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
            
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Toggle("", isOn: $viewModel.excludeCreditLimitExceeded)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    
                    Text("신용한도초과(증거금 100%) 종목 제외")
                        .scaledFont(size: 11.5, weight: .semibold, scale: fontScale)
                        .foregroundColor(viewModel.excludeCreditLimitExceeded ? .primary : .secondary)
                    
                    Spacer()
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            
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
                        valueText: String(Int(viewModel.maxEntrySentimentScore.rounded())) + " 점 미만",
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
    // [블럭 5/9]
    /// 📉 매도 전략 (익절 · 본전 청산 · 손절 · 선제 청산 OR 조건) 파라미터 섹션 — 라벨 좌측 On/Off 스위치 지원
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
            
            // 트레일링 스탑 익절 조건 카드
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
            
            // 매수가 복귀 즉시 본전 청산(Break-Even Stop) 카드
            toggleableParameterCard(
                title: "매수가 복귀 본전 청산 (수익 도달 후 보호)",
                isEnabled: $viewModel.useBreakEvenStop,
                valueText: String(format: "+%.2f %% 도달 시 가동", viewModel.breakEvenArmProfitRate),
                value: $viewModel.breakEvenArmProfitRate,
                range: 0.15...1.00,
                step: 0.05
            )
            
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
                        valueText: String(Int(viewModel.minExitSentimentScore.rounded())) + " 점 이하",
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
    // [블럭 6/9]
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
// [블럭 7/9]
/// 독립 팝업 시트 창으로 제공되는 '새 바스켓 만들기' 뷰
private struct NewBasketGroupSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: TradingDashboardViewModel
    let fontScale: CGFloat
    let onCreated: (String) -> Void
    
    @State private var basketName: String = ""
    @State private var basketType: WatchlistBasketType = .sector
    @State private var sectorName: String = ""
    @State private var selectedPresetID: UUID = UUID()
    
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "folder.badge.plus")
                    .scaledFont(size: 15, weight: .bold, scale: fontScale)
                    .foregroundColor(.accentColor)
                Text("새 감시 바스켓 만들기")
                    .scaledFont(size: 15, weight: .bold, scale: fontScale)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .scaledFont(size: 15, scale: fontScale)
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
            
            Divider()
            
            VStack(alignment: .leading, spacing: 6) {
                Text("1. 바스켓 분류 선택")
                    .scaledFont(size: 11.5, weight: .bold, scale: fontScale)
                    .foregroundColor(.secondary)
                
                Picker("바스켓 분류", selection: $basketType) {
                    ForEach(WatchlistBasketType.allCases) { bType in
                        Text(bType.displayTitle).tag(bType)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
            
            VStack(alignment: .leading, spacing: 6) {
                Text("2. 바스켓 이름")
                    .scaledFont(size: 11.5, weight: .bold, scale: fontScale)
                    .foregroundColor(.secondary)
                
                TextField("예: 로봇 섹터 바스켓, 오전 돌파 주도주", text: $basketName)
                    .scaledFont(size: 12, scale: fontScale)
                    .textFieldStyle(.roundedBorder)
            }
            
            if basketType == .sector {
                VStack(alignment: .leading, spacing: 6) {
                    Text("3. 업종 · 섹터명")
                        .scaledFont(size: 11.5, weight: .bold, scale: fontScale)
                        .foregroundColor(.secondary)
                    
                    TextField("예: 로봇, 반도체, 전력설비, 조선", text: $sectorName)
                        .scaledFont(size: 12, scale: fontScale)
                        .textFieldStyle(.roundedBorder)
                }
            }
            
            VStack(alignment: .leading, spacing: 6) {
                Text(basketType == .sector ? "4. 전담 매매 전략 프리셋 (1:1 연결)" : "3. 전담 매매 전략 프리셋 (1:1 연결)")
                    .scaledFont(size: 11.5, weight: .bold, scale: fontScale)
                    .foregroundColor(.secondary)
                
                Picker("전담 전략 프리셋", selection: $selectedPresetID) {
                    ForEach(viewModel.savedPresets) { preset in
                        Text(preset.name).tag(preset.id)
                    }
                }
                .labelsHidden()
            }
            
            Spacer(minLength: 8)
            
            HStack(spacing: 8) {
                Spacer()
                Button("취소") {
                    dismiss()
                }
                .scaledFont(size: 12, scale: fontScale)
                .buttonStyle(.bordered)
                
                Button("바스켓 생성 및 활성화") {
                    let trimmed = basketName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    viewModel.createBasketGroup(
                        name: trimmed,
                        basketType: basketType,
                        sectorName: basketType == .sector ? sectorName : nil,
                        assignedPresetID: selectedPresetID
                    )
                    onCreated(trimmed)
                    dismiss()
                }
                .scaledFont(size: 12, weight: .bold, scale: fontScale)
                .buttonStyle(.borderedProminent)
                .disabled(basketName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420 * fontScale, height: (basketType == .sector ? 330 : 275) * fontScale)
        .onAppear {
            selectedPresetID = viewModel.selectedPresetID
        }
    }
}
// [블럭 8/9]
/// 독립 팝업 시트 창으로 제공되는 '바스켓 변경(분류·이름·섹터·전담전략 수정 및 종목 검색·추가/제거)' 통합 뷰
private struct EditBasketGroupSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: TradingDashboardViewModel
    @ObservedObject var nameResolver: StockNameResolver
    let targetGroup: WatchlistBasketGroup
    let fontScale: CGFloat
    let onSaved: (String) -> Void
    
    @State private var editedName: String = ""
    @State private var editedType: WatchlistBasketType = .custom
    @State private var editedSectorName: String = ""
    @State private var editedPresetID: UUID = UUID()
    @State private var stockSearchText: String = ""
    
    var body: some View {
        let candidates = Array(
            nameResolver.searchStocks(
                query: stockSearchText,
                excluding: Set(viewModel.watchlist)
            ).prefix(5)
        )
        
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Image(systemName: "slider.horizontal.3")
                    .scaledFont(size: 15, weight: .bold, scale: fontScale)
                    .foregroundColor(.accentColor)
                Text("바스켓 변경 · 종목 관리")
                    .scaledFont(size: 15, weight: .bold, scale: fontScale)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .scaledFont(size: 15, scale: fontScale)
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
            
            Divider()
            
            VStack(alignment: .leading, spacing: 5) {
                Text("1. 바스켓 분류 선택")
                    .scaledFont(size: 11, weight: .bold, scale: fontScale)
                    .foregroundColor(.secondary)
                
                Picker("바스켓 분류", selection: $editedType) {
                    ForEach(WatchlistBasketType.allCases) { bType in
                        Text(bType.displayTitle).tag(bType)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
            
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("2. 바스켓 이름")
                        .scaledFont(size: 11, weight: .bold, scale: fontScale)
                        .foregroundColor(.secondary)
                    
                    TextField("바스켓 이름 입력", text: $editedName)
                        .scaledFont(size: 12, scale: fontScale)
                        .textFieldStyle(.roundedBorder)
                }
                
                if editedType == .sector {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("3. 업종 · 섹터명")
                            .scaledFont(size: 11, weight: .bold, scale: fontScale)
                            .foregroundColor(.secondary)
                        
                        TextField("예: 로봇, 반도체, 전력설비", text: $editedSectorName)
                            .scaledFont(size: 12, scale: fontScale)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }
            
            VStack(alignment: .leading, spacing: 5) {
                Text(editedType == .sector ? "4. 전담 매매 전략 프리셋 (1:1 연결)" : "3. 전담 매매 전략 프리셋 (1:1 연결)")
                    .scaledFont(size: 11, weight: .bold, scale: fontScale)
                    .foregroundColor(.secondary)
                
                Picker("전담 전략 프리셋", selection: $editedPresetID) {
                    ForEach(viewModel.savedPresets) { preset in
                        Text(preset.name).tag(preset.id)
                    }
                }
                .labelsHidden()
            }
            
            Divider()
            // [블럭 9/9]
            VStack(alignment: .leading, spacing: 6) {
                Text("종목 검색 및 바스켓 추가")
                    .scaledFont(size: 11.5, weight: .bold, scale: fontScale)
                    .foregroundColor(.accentColor)
                
                HStack(spacing: 6) {
                    TextField("종목명 또는 6자리 코드 입력 (예: 한미반도체, 005930)", text: $stockSearchText)
                        .scaledFont(size: 12, scale: fontScale)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            addFirstSearchCandidate(candidates: candidates)
                        }
                    
                    Button("추가") {
                        addFirstSearchCandidate(candidates: candidates)
                    }
                    .scaledFont(size: 11.5, weight: .semibold, scale: fontScale)
                    .buttonStyle(.borderedProminent)
                    .disabled(stockSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                
                if !candidates.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(candidates) { item in
                            Button {
                                viewModel.selectSearchItem(item)
                                stockSearchText = ""
                            } label: {
                                HStack(spacing: 6) {
                                    Text(item.name)
                                        .scaledFont(size: 11.5, weight: .semibold, scale: fontScale)
                                    Text("(" + item.symbol + ")")
                                        .scaledFont(size: 10, design: .monospaced, scale: fontScale)
                                        .foregroundColor(.secondary)
                                    if item.nxtEnable == "Y" {
                                        Text("NXT")
                                            .scaledFont(size: 9, weight: .bold, scale: fontScale)
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(RoundedRectangle(cornerRadius: 3).fill(Color.blue.opacity(0.15)))
                                            .foregroundColor(.blue)
                                    }
                                    Spacer()
                                    if item.marketCapRank > 0 {
                                        Text(item.marketType + " " + String(item.marketCapRank) + "위")
                                            .scaledFont(size: 10, design: .monospaced, scale: fontScale)
                                            .foregroundColor(.secondary)
                                    }
                                    Image(systemName: "plus.circle.fill")
                                        .scaledFont(size: 12, scale: fontScale)
                                        .foregroundColor(.accentColor)
                                }
                                .padding(.vertical, 4)
                                .padding(.horizontal, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: .controlBackgroundColor)))
                        }
                    }
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.28)))
                }
            }
            
            VStack(alignment: .leading, spacing: 5) {
                Text("현재 바스켓 소속 종목 (" + String(viewModel.watchlist.count) + "개)")
                    .scaledFont(size: 11, weight: .bold, scale: fontScale)
                    .foregroundColor(.secondary)
                
                if viewModel.watchlist.isEmpty {
                    Text("담긴 종목이 없습니다.")
                        .scaledFont(size: 11, scale: fontScale)
                        .foregroundColor(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(spacing: 4) {
                            ForEach(viewModel.watchlist, id: \.self) { sym in
                                HStack {
                                    Text(nameResolver.displayName(for: sym))
                                        .scaledFont(size: 11.5, weight: .semibold, scale: fontScale)
                                    Text("(" + sym + ")")
                                        .scaledFont(size: 10, design: .monospaced, scale: fontScale)
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    Button {
                                        viewModel.removeSymbolFromWatchlist(sym)
                                    } label: {
                                        Image(systemName: "trash")
                                            .scaledFont(size: 11, scale: fontScale)
                                            .foregroundColor(.red)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .controlBackgroundColor)))
                            }
                        }
                    }
                    .frame(maxHeight: 135 * fontScale)
                }
            }
            
            Spacer(minLength: 4)
            
            HStack(spacing: 8) {
                Spacer()
                Button("닫기") {
                    dismiss()
                }
                .scaledFont(size: 12, scale: fontScale)
                .buttonStyle(.bordered)
                
                Button("변경사항 저장") {
                    commitChanges()
                }
                .scaledFont(size: 12, weight: .bold, scale: fontScale)
                .buttonStyle(.borderedProminent)
                .disabled(editedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480 * fontScale, height: 610 * fontScale)
        .onAppear {
            editedName = targetGroup.name
            editedType = targetGroup.basketType
            editedSectorName = targetGroup.sectorName ?? ""
            editedPresetID = targetGroup.assignedPresetID ?? viewModel.selectedPresetID
        }
    }
    
    private func addFirstSearchCandidate(candidates: [StockSearchItem]) {
        let trimmed = stockSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed.count == 6, trimmed.allSatisfy({ $0.isNumber }) {
            if !viewModel.watchlist.contains(trimmed) {
                viewModel.watchlist.append(trimmed)
            }
            stockSearchText = ""
            return
        }
        if let first = candidates.first {
            viewModel.selectSearchItem(first)
            stockSearchText = ""
        }
    }
    
    private func commitChanges() {
        let trimmed = editedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        viewModel.renameActiveBasketGroup(
            newName: trimmed,
            basketType: editedType,
            sectorName: editedType == .sector ? editedSectorName : nil
        )
        viewModel.assignPresetToActiveBasket(presetID: editedPresetID)
        onSaved(trimmed)
        dismiss()
    }
}
