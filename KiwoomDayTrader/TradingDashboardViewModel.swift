// [블럭 1/4]
// ============================================================================
// 파일명: TradingDashboardViewModel.swift
// 설명: 바스켓 그룹화(SECTOR/CUSTOM · 고정 바스켓 보호 · 1:1 전담 전략 프리셋 자동 전환), 시세 스트림 동기화 및 전략 프리셋 관리 뷰모델 모듈
// 변경이력:
// 1. 2026-12-26 17:45, 바스켓 종목 추가·삭제 시 활성 시세 스트림에 즉시 동기화 및 기본 3분봉 각도 필터 반영
// 2. 2026-12-26 18:10, 시뮬레이션 기본 예수금(50,000,000원)·20% 투입한도액(10,000,000원)·일일 손실한도 기본값(150,000원) 반영
// 3. 2026-12-27 16:12, 선택된 프리셋 대비 현재 파라미터 수정 여부 감지(hasModifiedSelectedPreset) 및 현재설정 덮어쓰기(updateSelectedPresetWithCurrent) 추가
// 4. 2026-12-27 16:30, 모든 매수·매도 조건별 On/Off 스위치 상태 추가 및 전략 엔진 연동
// 5. 2026-12-27 18:15, 매매전략 교체 완료 로그에 현재 선택된 프리셋 이름을 표시하도록 presetName 전달 추가
// 6. 2026-12-27 20:54, 클린 빌드·재빌드 후에도 감시 종목 바스켓이 보존되도록 SwiftData(AppPersistentSwiftDataStore) 영구 저장소 연동
// 7. 2026-12-28 23:05, 30건 로드맵 1단계: 바스켓 그룹화(WatchlistBasketGroup) 전환 시 전담 전략 프리셋 1:1 자동 적용, 새 바스켓 생성, 고정 바스켓 보호 및 종목 전체 비우기 구현
// ============================================================================

import Foundation
import Combine

/// 실시간 관제 대시보드 상태 관리 및 비즈니스 액션 처리 뷰모델 클래스
@MainActor
final class TradingDashboardViewModel: ObservableObject {
    @Published var selectedStrategyMode: TradingStrategyMode = .priceDefense
    @Published var useVWAPChaseLimit: Bool = true
    @Published var maxVWAPChasePercent: Double = 2.50
    
    @Published var savedPresets: [StrategyPreset] = .init()
    @Published var selectedPresetID: UUID
    
    @Published var basketGroups: [WatchlistBasketGroup] = .init()
    @Published var activeBasketGroupID: String = AppPersistentSwiftDataStore.primaryDefaultGroupID
    
    private var isSwitchingBasketProgrammatically: Bool = false
    
    @Published var watchlist: [String] = .init() {
        didSet {
            guard watchlist != oldValue, !isSwitchingBasketProgrammatically else { return }
            saveWatchlistToPersistentStore()
            syncWatchlistWithActiveStream()
        }
    }
    @Published var searchQuery: String = ""
    @Published var maxBudgetText: String = "1,000,000"
    @Published var dailyLossLimitText: String = "150,000"
    @Published var preventMarginTrading: Bool = true
    @Published var excludeCreditLimitExceeded: Bool = false
    @Published var simulationDepositText: String = "50,000,000"
    
    @Published var selectedMATimeframe: CandleTimeframeOption = .min3
    @Published var useMA3Angle: Bool = false
    @Published var minAngleMA3: Double = 10.0
    @Published var useMA5Angle: Bool = false
    @Published var minAngleMA5: Double = 10.0
    @Published var useMA20Angle: Bool = true
    @Published var minAngleMA20: Double = 0.0
    @Published var useAbove3MinMA20: Bool = true
    @Published var maxMA20DeviationPercent: Double = 2.5
    
    @Published var useBidAskRatio: Bool = true
    @Published var minBidAskRatio: Double = 1.50
    @Published var useBuyPressure: Bool = true
    @Published var minBuyPressure: Double = 0.65
    @Published var useDefenseScore: Bool = true
    @Published var minDefenseScore: Double = 0.70
    @Published var useBidCancellation: Bool = true
    @Published var maxBidCancellationRate: Double = 0.25
    
    @Published var useTrailingProfit: Bool = true
    @Published var targetProfitRate: Double = 1.50
    @Published var trailingStopDropRate: Double = 0.40
    @Published var useBreakEvenStop: Bool = true
    @Published var breakEvenArmProfitRate: Double = 0.30
    @Published var reentryCooldownMinutes: Int = 3
    @Published var useStopLoss: Bool = true
    @Published var stopLossRate: Double = -0.80
    @Published var useVWAPSupportExit: Bool = true
    
    @Published var useSellWallExit: Bool = true
    @Published var maxSellToBuyWallRatio: Double = 2.5
    
    @Published var useSentimentOverheatBlock: Bool = true
    @Published var maxEntrySentimentScore: Double = 88.0
    @Published var useSentimentPanicExit: Bool = true
    @Published var minExitSentimentScore: Double = 20.0
    
    @Published var showLiquidateConfirm: Bool = false
    
    private let container: AppDependencyContainer
    private let presetStore = StrategyPresetStore()
    private var cancellables = Set<AnyCancellable>()
    
    var activeBasketGroup: WatchlistBasketGroup? {
        basketGroups.first(where: { $0.id == activeBasketGroupID }) ?? basketGroups.first
    }
    
    init(container: AppDependencyContainer) {
        self.container = container
        let loaded = presetStore.loadPresets()
        self.savedPresets = loaded
        
        let groups = AppPersistentSwiftDataStore.loadBasketGroups()
        self.basketGroups = groups
        
        let activeGroup = groups.first(where: { $0.isActive }) ?? groups.first
        let initialPreset = activeGroup?.assignedPresetID.flatMap { pid in
            loaded.first(where: { $0.id == pid })
        } ?? loaded.first ?? StrategyPreset.defaultPresets[0]
        
        self.selectedPresetID = initialPreset.id
        if let active = activeGroup {
            self.activeBasketGroupID = active.id
            self.isSwitchingBasketProgrammatically = true
            self.watchlist = active.symbols
            self.isSwitchingBasketProgrammatically = false
        } else {
            self.watchlist = AppPersistentSwiftDataStore.loadWatchlist()
        }
        
        applyPresetValues(initialPreset)
        
        container.$isSimulationMode
            .receive(on: RunLoop.main)
            .sink { [weak self] isSim in
                guard let self = self, isSim else { return }
                let deposit = self.container.simulationInitialDeposit
                let twentyPct = max(10_000, deposit / 5)
                self.simulationDepositText = CurrencyFormatter.formatDecimal(deposit)
                self.maxBudgetText = CurrencyFormatter.formatDecimal(twentyPct)
            }
            .store(in: &cancellables)
    }
    
    private func saveWatchlistToPersistentStore() {
        AppPersistentSwiftDataStore.saveSymbols(watchlist, inGroup: activeBasketGroupID)
        reloadBasketGroupsFromStore()
    }
    
    func reloadBasketGroupsFromStore() {
        self.basketGroups = AppPersistentSwiftDataStore.loadBasketGroups()
    }
    
    // [블럭 2/4]
    // MARK: - 바스켓 그룹화 & 전담 전략 프리셋 1:1 관리 액션
    
    /// 바스켓 그룹을 전환하고 해당 바스켓의 종목 리스트 및 1:1 연결된 전담 전략 프리셋을 자동 적용하는 메서드
    func switchBasketGroup(id groupID: String) {
        guard let target = basketGroups.first(where: { $0.id == groupID }) else { return }
        AppPersistentSwiftDataStore.setActiveBasketGroup(groupID: groupID)
        reloadBasketGroupsFromStore()
        
        self.activeBasketGroupID = target.id
        self.isSwitchingBasketProgrammatically = true
        self.watchlist = target.symbols
        self.isSwitchingBasketProgrammatically = false
        
        if let assignedPID = target.assignedPresetID,
           savedPresets.contains(where: { $0.id == assignedPID }) {
            self.selectedPresetID = assignedPID
            applyPreset(id: assignedPID)
        }
        
        syncWatchlistWithActiveStream()
        preloadMetrics(for: target.symbols)
    }
    
    /// 새로운 업종·섹터(SECTOR) 또는 사용자 정의(CUSTOM) 바스켓을 생성하고 전담 전략 프리셋과 1:1 연결하는 메서드
    func createBasketGroup(
        name: String,
        basketType: WatchlistBasketType,
        sectorName: String?,
        assignedPresetID: UUID?,
        initialSymbols: [String] = .init()
    ) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        
        let created = AppPersistentSwiftDataStore.createBasketGroup(
            name: trimmedName,
            basketType: basketType,
            sectorName: sectorName,
            assignedPresetID: assignedPresetID ?? selectedPresetID,
            initialSymbols: initialSymbols,
            activateImmediately: true
        )
        reloadBasketGroupsFromStore()
        switchBasketGroup(id: created.id)
    }
    
    /// 현재 활성 바스켓에 1:1로 연결된 전담 전략 프리셋을 변경하는 메서드
    func assignPresetToActiveBasket(presetID: UUID) {
        AppPersistentSwiftDataStore.updateBasketGroup(
            groupID: activeBasketGroupID,
            assignedPresetID: presetID
        )
        reloadBasketGroupsFromStore()
        self.selectedPresetID = presetID
        applyPreset(id: presetID)
    }
    
    /// 현재 활성 바스켓의 이름·분류·섹터명을 수정하는 메서드 (고정 시스템 바스켓은 보호됨)
    func renameActiveBasketGroup(newName: String, basketType: WatchlistBasketType, sectorName: String?) {
        AppPersistentSwiftDataStore.updateBasketGroup(
            groupID: activeBasketGroupID,
            name: newName,
            basketType: basketType,
            sectorName: sectorName,
            assignedPresetID: activeBasketGroup?.assignedPresetID ?? selectedPresetID
        )
        reloadBasketGroupsFromStore()
    }
    
    /// 고정 바스켓을 포함한 현재 활성 바스켓의 소속 종목을 모두 비우는(0개 초기화) 메서드
    func clearActiveBasketSymbols() {
        AppPersistentSwiftDataStore.clearAllSymbols(inGroup: activeBasketGroupID)
        reloadBasketGroupsFromStore()
        self.isSwitchingBasketProgrammatically = true
        self.watchlist = .init()
        self.isSwitchingBasketProgrammatically = false
        syncWatchlistWithActiveStream()
    }
    
    /// 현재 활성 바스켓 그룹을 삭제하는 메서드 (고정 시스템 바스켓은 삭제 차단)
    @discardableResult
    func deleteActiveBasketGroup() -> Bool {
        let deleted = AppPersistentSwiftDataStore.deleteBasketGroup(groupID: activeBasketGroupID)
        guard deleted else { return false }
        reloadBasketGroupsFromStore()
        if let nextActive = basketGroups.first(where: { $0.isActive }) ?? basketGroups.first {
            switchBasketGroup(id: nextActive.id)
        }
        return true
    }
    
    func isDefaultPreset(id: UUID) -> Bool {
        return StrategyPreset.defaultPresets.contains { $0.id == id }
    }
    
    /// 현재 선택된 프리셋의 표시 이름(파라미터 변경 시 "(수정됨)" 병기)을 반환하는 계산 프로퍼티
    var activePresetDisplayName: String {
        guard let selected = savedPresets.first(where: { $0.id == selectedPresetID }) else {
            return "사용자 정의 설정"
        }
        return hasModifiedSelectedPreset ? "\(selected.name) (수정됨)" : selected.name
    }
    
    /// 현재 화면에 설정된 파라미터가 선택된 프리셋의 저장된 값과 달라졌는지 판별하는 계산 프로퍼티
    var hasModifiedSelectedPreset: Bool {
        guard let selected = savedPresets.first(where: { $0.id == selectedPresetID }) else {
            return false
        }
        let budget = Int(maxBudgetText.filter { $0.isNumber }) ?? selected.maxBudgetPerSymbol
        let lossLimit = Int(dailyLossLimitText.filter { $0.isNumber }) ?? selected.dailyLossLimit
        
        let isBudgetSame = container.isSimulationMode || (budget == selected.maxBudgetPerSymbol)
        if !isBudgetSame { return true }
        if lossLimit != selected.dailyLossLimit { return true }
        if preventMarginTrading != selected.preventMarginTrading { return true }
        if excludeCreditLimitExceeded != selected.excludeCreditLimitExceeded { return true }
        
        if useMA3Angle != selected.useMA3 { return true }
        if abs(minAngleMA3 - selected.minAngleMA3) > 0.01 { return true }
        if useMA5Angle != selected.useMA5 { return true }
        if abs(minAngleMA5 - selected.minAngleMA5) > 0.01 { return true }
        if useMA20Angle != selected.useMA20 { return true }
        if abs(minAngleMA20 - selected.minAngleMA20) > 0.01 { return true }
        if useAbove3MinMA20 != selected.useAbove3MinMA20 { return true }
        
        if useBidAskRatio != selected.useBidAskRatio { return true }
        if abs(minBidAskRatio - selected.minBidAskRatio) > 0.001 { return true }
        if useBuyPressure != selected.useBuyPressure { return true }
        if abs(minBuyPressure - selected.minBuyPressure) > 0.001 { return true }
        if useDefenseScore != selected.useDefenseScore { return true }
        if abs(minDefenseScore - selected.minDefenseScore) > 0.001 { return true }
        if useBidCancellation != selected.useBidCancellation { return true }
        if abs(maxBidCancellationRate - selected.maxBidCancellationRate) > 0.001 { return true }
        
        if useTrailingProfit != selected.useTrailingProfit { return true }
        if abs(targetProfitRate - selected.targetProfitRate) > 0.001 { return true }
        if abs(trailingStopDropRate - selected.trailingStopDropRate) > 0.001 { return true }
        if useBreakEvenStop != selected.useBreakEvenStop { return true }
        if abs(breakEvenArmProfitRate - selected.breakEvenArmProfitRate) > 0.001 { return true }
        if useStopLoss != selected.useStopLoss { return true }
        if abs(stopLossRate - selected.stopLossRate) > 0.001 { return true }
        
        if useSellWallExit != selected.useSellWallExit { return true }
        if abs(maxSellToBuyWallRatio - selected.maxSellToBuyWallRatio) > 0.001 { return true }
        
        if useSentimentOverheatBlock != selected.useSentimentOverheatBlock { return true }
        if Int(maxEntrySentimentScore.rounded()) != selected.maxEntrySentimentScore { return true }
        if useSentimentPanicExit != selected.useSentimentPanicExit { return true }
        if Int(minExitSentimentScore.rounded()) != selected.minExitSentimentScore { return true }
        
        return false
    }
    
    // [블럭 3/4]
    func applyPreset(id: UUID) {
        guard let preset = savedPresets.first(where: { $0.id == id }) else { return }
        applyPresetValues(preset)
        if container.isSimulationMode {
            let twentyPct = max(10_000, container.simulationInitialDeposit / 5)
            maxBudgetText = CurrencyFormatter.formatDecimal(twentyPct)
        }
        applyBudgetAndRiskConfiguration()
        applyStrategyParameters()
    }
    
    func restorePresetsFromBackup(_ restoredPresets: [StrategyPreset], restoredWatchlist: [String]? = nil) {
        if let list = restoredWatchlist, !list.isEmpty {
            self.watchlist = list
        }
        guard !restoredPresets.isEmpty else { return }
        self.savedPresets = restoredPresets
        presetStore.savePresets(restoredPresets)
        if let first = restoredPresets.first {
            self.selectedPresetID = first.id
            applyPreset(id: first.id)
        }
    }
    
    func saveCurrentAsPreset(name: String) {
        let newPreset = buildPresetSnapshot(id: UUID(), name: name)
        savedPresets.append(newPreset)
        presetStore.savePresets(savedPresets)
        selectedPresetID = newPreset.id
        AppPersistentSwiftDataStore.updateBasketGroup(
            groupID: activeBasketGroupID,
            assignedPresetID: newPreset.id
        )
        reloadBasketGroupsFromStore()
        applyBudgetAndRiskConfiguration()
        applyStrategyParameters()
    }
    
    /// 이미 선택되어 있는 사용자 프리셋의 파라미터를 현재 화면의 변경된 설정으로 덮어쓰기 저장하는 메서드
    @discardableResult
    func updateSelectedPresetWithCurrent() -> String? {
        guard !isDefaultPreset(id: selectedPresetID),
              let idx = savedPresets.firstIndex(where: { $0.id == selectedPresetID }) else {
            return nil
        }
        let existing = savedPresets[idx]
        let updated = buildPresetSnapshot(id: existing.id, name: existing.name)
        savedPresets[idx] = updated
        presetStore.savePresets(savedPresets)
        applyBudgetAndRiskConfiguration()
        applyStrategyParameters()
        return existing.name
    }
    
    private func buildPresetSnapshot(id: UUID, name: String) -> StrategyPreset {
        let existing = savedPresets.first(where: { $0.id == id })
        let parsedBudget = Int(maxBudgetText.filter { $0.isNumber }) ?? 1_000_000
        let resolvedBudget = container.isSimulationMode ? (existing?.maxBudgetPerSymbol ?? parsedBudget) : parsedBudget
        let lossLimit = Int(dailyLossLimitText.filter { $0.isNumber }) ?? 150_000
        
        return StrategyPreset(
            id: id,
            name: name,
            maxBudgetPerSymbol: resolvedBudget,
            dailyLossLimit: lossLimit,
            preventMarginTrading: preventMarginTrading,
            excludeCreditLimitExceeded: excludeCreditLimitExceeded,
            useMA3: useMA3Angle, minAngleMA3: minAngleMA3,
            useMA5: useMA5Angle, minAngleMA5: minAngleMA5,
            useMA20: useMA20Angle, minAngleMA20: minAngleMA20,
            useAbove3MinMA20: useAbove3MinMA20, maxMA20DeviationPercent: maxMA20DeviationPercent,
            useBidAskRatio: useBidAskRatio, minBidAskRatio: minBidAskRatio,
            useBuyPressure: useBuyPressure, minBuyPressure: minBuyPressure,
            useDefenseScore: useDefenseScore, minDefenseScore: minDefenseScore,
            useBidCancellation: useBidCancellation, maxBidCancellationRate: maxBidCancellationRate,
            useTrailingProfit: useTrailingProfit, targetProfitRate: targetProfitRate, trailingStopDropRate: trailingStopDropRate,
            useBreakEvenStop: useBreakEvenStop, breakEvenArmProfitRate: breakEvenArmProfitRate, reentryCooldownMinutes: reentryCooldownMinutes,
            useStopLoss: useStopLoss, stopLossRate: stopLossRate,
            useSellWallExit: useSellWallExit,
            maxSellToBuyWallRatio: maxSellToBuyWallRatio,
            useSentimentOverheatBlock: useSentimentOverheatBlock,
            maxEntrySentimentScore: Int(maxEntrySentimentScore.rounded()),
            useSentimentPanicExit: useSentimentPanicExit,
            minExitSentimentScore: Int(minExitSentimentScore.rounded())
        )
    }
    
    func deletePreset(id: UUID) {
        guard !isDefaultPreset(id: id) else { return }
        savedPresets.removeAll { $0.id == id }
        presetStore.savePresets(savedPresets)
        if let fallback = savedPresets.first {
            selectedPresetID = fallback.id
            applyPreset(id: fallback.id)
        }
    }
    
    private func applyPresetValues(_ preset: StrategyPreset) {
        maxBudgetText = CurrencyFormatter.formatDecimal(preset.maxBudgetPerSymbol)
        dailyLossLimitText = CurrencyFormatter.formatDecimal(preset.dailyLossLimit)
        preventMarginTrading = preset.preventMarginTrading
        excludeCreditLimitExceeded = preset.excludeCreditLimitExceeded
        
        useMA3Angle = preset.useMA3
        minAngleMA3 = preset.minAngleMA3
        useMA5Angle = preset.useMA5
        minAngleMA5 = preset.minAngleMA5
        useMA20Angle = preset.useMA20
        minAngleMA20 = preset.minAngleMA20
        useAbove3MinMA20 = preset.useAbove3MinMA20
        maxMA20DeviationPercent = preset.maxMA20DeviationPercent
        
        useBidAskRatio = preset.useBidAskRatio
        minBidAskRatio = preset.minBidAskRatio
        useBuyPressure = preset.useBuyPressure
        minBuyPressure = preset.minBuyPressure
        useDefenseScore = preset.useDefenseScore
        minDefenseScore = preset.minDefenseScore
        useBidCancellation = preset.useBidCancellation
        maxBidCancellationRate = preset.maxBidCancellationRate
        
        useTrailingProfit = preset.useTrailingProfit
        targetProfitRate = preset.targetProfitRate
        trailingStopDropRate = preset.trailingStopDropRate
        useBreakEvenStop = preset.useBreakEvenStop
        breakEvenArmProfitRate = preset.breakEvenArmProfitRate
        reentryCooldownMinutes = preset.reentryCooldownMinutes
        useStopLoss = preset.useStopLoss
        stopLossRate = preset.stopLossRate
        
        useSellWallExit = preset.useSellWallExit
        maxSellToBuyWallRatio = preset.maxSellToBuyWallRatio
        useSentimentOverheatBlock = preset.useSentimentOverheatBlock
        maxEntrySentimentScore = Double(preset.maxEntrySentimentScore)
        useSentimentPanicExit = preset.useSentimentPanicExit
        minExitSentimentScore = Double(preset.minExitSentimentScore)
    }
    
    // [블럭 4/4]
    func selectSearchItem(_ item: StockSearchItem) {
        guard !watchlist.contains(item.symbol) else {
            searchQuery = ""
            return
        }
        watchlist.append(item.symbol)
        searchQuery = ""
    }
    
    func submitSearchQuery() {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        
        if trimmed.count == 6, trimmed.allSatisfy({ $0.isNumber }) {
            if !watchlist.contains(trimmed) {
                watchlist.append(trimmed)
            }
            searchQuery = ""
            return
        }
        
        let matches = container.nameResolver.searchStocks(query: trimmed, excluding: Set(watchlist))
        if let firstMatch = matches.first {
            selectSearchItem(firstMatch)
        }
    }
    
    func removeSymbolFromWatchlist(_ symbol: String) {
        watchlist.removeAll { $0 == symbol }
    }
    
    func syncWatchlistWithActiveStream() {
        let activeCoordinator = container.coordinator
        let currentList = watchlist
        Task {
            await activeCoordinator.updateWatchlist(currentList)
        }
    }
    
    func preloadMetrics(for symbols: [String]? = nil) {
        let targetSymbols = symbols ?? watchlist
        guard !targetSymbols.isEmpty, container.currentCredentials.isValid, !container.isSimulationMode else { return }
        let activeCoordinator = container.coordinator
        Task {
            await activeCoordinator.warmupHistoricalCandles(for: targetSymbols)
        }
    }
    
    func applyBudgetAndRiskConfiguration() {
        let budgetDigits = maxBudgetText.filter { $0.isNumber }
        let lossDigits = dailyLossLimitText.filter { $0.isNumber }
        
        let validBudget = Int(budgetDigits).flatMap { $0 >= 10_000 ? $0 : nil }
        let validLossLimit = Int(lossDigits).flatMap { $0 >= 10_000 ? $0 : nil }
        let preventMargin = preventMarginTrading
        
        let activeCoordinator = container.coordinator
        Task {
            await activeCoordinator.updateTradingConfiguration(
                newBudget: validBudget,
                newDailyLossLimit: validLossLimit,
                preventMarginTrading: preventMargin
            )
        }
    }
    
    func applySimulationDeposit() {
        let digitsOnly = simulationDepositText.filter { $0.isNumber }
        guard let deposit = Int(digitsOnly), deposit >= 100_000 else { return }
        let twentyPct = max(10_000, deposit / 5)
        self.maxBudgetText = CurrencyFormatter.formatDecimal(twentyPct)
        Task {
            await container.updateSimulationDeposit(deposit)
        }
    }
    
    func applyStrategyParameters() {
        let updatedStrategy = buildCurrentStrategy()
        let selectedTf = selectedMATimeframe
        let presetTitle = activePresetDisplayName
        let activeCoordinator = container.coordinator
        Task {
            await activeCoordinator.updateTradingConfiguration(
                newStrategy: updatedStrategy,
                presetName: presetTitle,
                angleTimeframe: selectedTf
            )
        }
    }
    
    func toggleMarketStreaming() {
        let activeCoordinator = container.coordinator
        let currentWatchlist = watchlist
        Task {
            if activeCoordinator.isStreaming {
                await activeCoordinator.stopMarketStreaming()
            } else {
                await activeCoordinator.startMarketStreaming(watchlist: currentWatchlist)
            }
        }
    }
    
    func toggleAutoTrading() {
        let activeCoordinator = container.coordinator
        let budget = Int(maxBudgetText.filter { $0.isNumber }) ?? 1_000_000
        let lossLimit = Int(dailyLossLimitText.filter { $0.isNumber }) ?? 150_000
        let preventMargin = preventMarginTrading
        let currentStrategy = buildCurrentStrategy()
        let selectedTf = selectedMATimeframe
        let presetTitle = activePresetDisplayName
        let currentWatchlist = watchlist
        
        Task {
            if activeCoordinator.isAutoTradingEnabled {
                await activeCoordinator.stopAutoTrading()
            } else {
                await activeCoordinator.updateTradingConfiguration(
                    newStrategy: currentStrategy,
                    presetName: presetTitle,
                    angleTimeframe: selectedTf,
                    newBudget: budget,
                    newDailyLossLimit: lossLimit,
                    preventMarginTrading: preventMargin
                )
                await activeCoordinator.startAutoTrading(watchlist: currentWatchlist)
            }
        }
    }
    
    func liquidateAllPositions() {
        let activeCoordinator = container.coordinator
        Task {
            await activeCoordinator.liquidateAllPositions()
        }
    }
    
    func triggerEmergencyStop() {
        let activeCoordinator = container.coordinator
        Task {
            await activeCoordinator.triggerEmergencyStop()
        }
    }
    
    private func buildCurrentStrategy() -> TradingStrategyProtocol {
        let angleRule = MovingAverageAngleRule(
            timeframe: selectedMATimeframe,
            useMA3: useMA3Angle,
            minAngleMA3: minAngleMA3,
            useMA5: useMA5Angle,
            minAngleMA5: minAngleMA5,
            useMA20: useMA20Angle,
            minAngleMA20: minAngleMA20
        )
        
        let overheatMax = Int(maxEntrySentimentScore.rounded())
        let panicMin = Int(minExitSentimentScore.rounded())
        
        switch selectedStrategyMode {
        case .priceDefense:
            return PriceDefenseMomentumStrategy(
                useBidAskRatio: useBidAskRatio,
                minBidAskRatio: minBidAskRatio,
                useBuyPressure: useBuyPressure,
                minBuyPressure: minBuyPressure,
                useDefenseScore: useDefenseScore,
                minDefenseScore: minDefenseScore,
                useBidCancellation: useBidCancellation,
                maxBidCancellationRate: maxBidCancellationRate,
                maAngleRule: angleRule,
                useTrailingProfit: useTrailingProfit,
                targetProfitRate: targetProfitRate / 100.0,
                trailingStopDropRate: trailingStopDropRate / 100.0,
                useStopLoss: useStopLoss,
                stopLossRate: stopLossRate / 100.0,
                useSellWallExit: useSellWallExit,
                maxSellToBuyWallRatio: maxSellToBuyWallRatio,
                useSentimentOverheatBlock: useSentimentOverheatBlock,
                maxEntrySentimentScore: overheatMax,
                useSentimentPanicExit: useSentimentPanicExit,
                minExitSentimentScore: panicMin
            )
        case .vwapBreakout:
            return VWAPBreakoutMomentumStrategy(
                useBuyPressure: useBuyPressure,
                minBuyPressure: minBuyPressure,
                useBidCancellation: useBidCancellation,
                maxBidCancellationRate: maxBidCancellationRate,
                maAngleRule: angleRule,
                minVWAPBreakoutPercent: 0.05,
                useVWAPChaseLimit: useVWAPChaseLimit,
                maxVWAPChasePercent: maxVWAPChasePercent,
                useTrailingProfit: useTrailingProfit,
                targetProfitRate: targetProfitRate / 100.0,
                trailingStopDropRate: trailingStopDropRate / 100.0,
                useStopLoss: useStopLoss,
                stopLossRate: stopLossRate / 100.0,
                useVWAPSupportExit: useVWAPSupportExit,
                useSellWallExit: useSellWallExit,
                maxSellToBuyWallRatio: maxSellToBuyWallRatio,
                useSentimentOverheatBlock: useSentimentOverheatBlock,
                maxEntrySentimentScore: overheatMax,
                useSentimentPanicExit: useSentimentPanicExit,
                minExitSentimentScore: panicMin
            )
        }
    }
}

