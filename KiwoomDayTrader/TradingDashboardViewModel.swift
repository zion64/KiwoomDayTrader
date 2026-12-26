// ============================================================================
// 파일명: TradingDashboardViewModel.swift
// 생성일시: 2026-12-26 11:22:00
// 설명: 이평선 각도 기준 분봉(1·3·5분봉) 선택 상태 관리 및 전략 엔진·관제 패널 연동 뷰모델 모듈
// ============================================================================

import Foundation
import Combine

/// 실시간 관제 대시보드 상태 관리 및 비즈니스 액션 처리 뷰모델 클래스
@MainActor
final class TradingDashboardViewModel: ObservableObject {
    @Published var selectedStrategyMode: TradingStrategyMode = .priceDefense
    @Published var maxVWAPChasePercent: Double = 2.50
    
    @Published var savedPresets: [StrategyPreset] = []
    @Published var selectedPresetID: UUID
    
    @Published var watchlist: [String] = [] {
        didSet {
            saveWatchlistToDefaults()
        }
    }
    @Published var searchQuery: String = ""
    @Published var maxBudgetText: String = "1000000"
    @Published var dailyLossLimitText: String = "300000"
    @Published var preventMarginTrading: Bool = true
    @Published var simulationDepositText: String = "10000000"
    
    @Published var selectedMATimeframe: CandleTimeframeOption = .min1
    @Published var useMA3Angle: Bool = false
    @Published var minAngleMA3: Double = 10.0
    @Published var useMA5Angle: Bool = false
    @Published var minAngleMA5: Double = 10.0
    @Published var useMA20Angle: Bool = true
    @Published var minAngleMA20: Double = 0.0
    
    @Published var minBidAskRatio: Double = 1.50
    @Published var minBuyPressure: Double = 0.65
    @Published var minDefenseScore: Double = 0.70
    @Published var maxBidCancellationRate: Double = 0.25
    @Published var targetProfitRate: Double = 1.50
    @Published var trailingStopDropRate: Double = 0.40
    @Published var stopLossRate: Double = -0.80
    
    @Published var useSellWallExit: Bool = true
    @Published var maxSellToBuyWallRatio: Double = 2.5
    
    @Published var useSentimentOverheatBlock: Bool = true
    @Published var maxEntrySentimentScore: Double = 88.0
    @Published var useSentimentPanicExit: Bool = true
    @Published var minExitSentimentScore: Double = 20.0
    
    @Published var showLiquidateConfirm: Bool = false
    
    private let container: AppDependencyContainer
    private let presetStore = StrategyPresetStore()
    private let watchlistStorageKey = "com.kiwoomdaytrader.saved.watchlist.v1"
    
    init(container: AppDependencyContainer) {
        self.container = container
        let loaded = presetStore.loadPresets()
        self.savedPresets = loaded
        let first = loaded.first ?? StrategyPreset.defaultPresets[0]
        self.selectedPresetID = first.id
        
        if let savedList = UserDefaults.standard.stringArray(forKey: watchlistStorageKey) {
            self.watchlist = savedList
        } else {
            self.watchlist = ["005930", "000660", "035420"]
        }
        
        applyPresetValues(first)
    }
    
    private func saveWatchlistToDefaults() {
        UserDefaults.standard.set(watchlist, forKey: watchlistStorageKey)
    }
    
    func isDefaultPreset(id: UUID) -> Bool {
        return StrategyPreset.defaultPresets.contains { $0.id == id }
    }
    
    func applyPreset(id: UUID) {
        guard let preset = savedPresets.first(where: { $0.id == id }) else { return }
        applyPresetValues(preset)
        applyBudgetAndRiskConfiguration()
        applyStrategyParameters()
    }
    
    func restorePresetsFromBackup(_ restoredPresets: [StrategyPreset], restoredWatchlist: [String]? = nil) {
        if let list = restoredWatchlist, !list.isEmpty {
            self.watchlist = list
            syncWatchlistWithActiveStream()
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
        let budget = Int(maxBudgetText.filter { $0.isNumber }) ?? 1_000_000
        let lossLimit = Int(dailyLossLimitText.filter { $0.isNumber }) ?? 300_000
        
        let newPreset = StrategyPreset(
            id: UUID(),
            name: name,
            maxBudgetPerSymbol: budget,
            dailyLossLimit: lossLimit,
            preventMarginTrading: preventMarginTrading,
            useMA3: useMA3Angle, minAngleMA3: minAngleMA3,
            useMA5: useMA5Angle, minAngleMA5: minAngleMA5,
            useMA20: useMA20Angle, minAngleMA20: minAngleMA20,
            minBidAskRatio: minBidAskRatio,
            minBuyPressure: minBuyPressure,
            minDefenseScore: minDefenseScore,
            maxBidCancellationRate: maxBidCancellationRate,
            targetProfitRate: targetProfitRate,
            trailingStopDropRate: trailingStopDropRate,
            stopLossRate: stopLossRate,
            useSellWallExit: useSellWallExit,
            maxSellToBuyWallRatio: maxSellToBuyWallRatio,
            useSentimentOverheatBlock: useSentimentOverheatBlock,
            maxEntrySentimentScore: Int(maxEntrySentimentScore.rounded()),
            useSentimentPanicExit: useSentimentPanicExit,
            minExitSentimentScore: Int(minExitSentimentScore.rounded())
        )
        savedPresets.append(newPreset)
        presetStore.savePresets(savedPresets)
        selectedPresetID = newPreset.id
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
        maxBudgetText = String(preset.maxBudgetPerSymbol)
        dailyLossLimitText = String(preset.dailyLossLimit)
        preventMarginTrading = preset.preventMarginTrading
        
        useMA3Angle = preset.useMA3
        minAngleMA3 = preset.minAngleMA3
        useMA5Angle = preset.useMA5
        minAngleMA5 = preset.minAngleMA5
        useMA20Angle = preset.useMA20
        minAngleMA20 = preset.minAngleMA20
        
        minBidAskRatio = preset.minBidAskRatio
        minBuyPressure = preset.minBuyPressure
        minDefenseScore = preset.minDefenseScore
        maxBidCancellationRate = preset.maxBidCancellationRate
        targetProfitRate = preset.targetProfitRate
        trailingStopDropRate = preset.trailingStopDropRate
        stopLossRate = preset.stopLossRate
        useSellWallExit = preset.useSellWallExit
        maxSellToBuyWallRatio = preset.maxSellToBuyWallRatio
        useSentimentOverheatBlock = preset.useSentimentOverheatBlock
        maxEntrySentimentScore = Double(preset.maxEntrySentimentScore)
        useSentimentPanicExit = preset.useSentimentPanicExit
        minExitSentimentScore = Double(preset.minExitSentimentScore)
    }
    func selectSearchItem(_ item: StockSearchItem) {
        guard !watchlist.contains(item.symbol) else {
            searchQuery = ""
            return
        }
        watchlist.append(item.symbol)
        searchQuery = ""
        syncWatchlistWithActiveStream()
    }
    
    func submitSearchQuery() {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        
        if trimmed.count == 6, trimmed.allSatisfy({ $0.isNumber }) {
            if !watchlist.contains(trimmed) {
                watchlist.append(trimmed)
                syncWatchlistWithActiveStream()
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
        syncWatchlistWithActiveStream()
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
        Task {
            await container.updateSimulationDeposit(deposit)
        }
    }
    
    func applyStrategyParameters() {
        let updatedStrategy = buildCurrentStrategy()
        let selectedTf = selectedMATimeframe
        let activeCoordinator = container.coordinator
        Task {
            await activeCoordinator.updateTradingConfiguration(
                newStrategy: updatedStrategy,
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
        let lossLimit = Int(dailyLossLimitText.filter { $0.isNumber }) ?? 300_000
        let preventMargin = preventMarginTrading
        let currentStrategy = buildCurrentStrategy()
        let selectedTf = selectedMATimeframe
        let currentWatchlist = watchlist
        
        Task {
            if activeCoordinator.isAutoTradingEnabled {
                await activeCoordinator.stopAutoTrading()
            } else {
                await activeCoordinator.updateTradingConfiguration(
                    newStrategy: currentStrategy,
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
                minBidAskRatio: minBidAskRatio,
                minBuyPressure: minBuyPressure,
                minDefenseScore: minDefenseScore,
                maxBidCancellationRate: maxBidCancellationRate,
                maAngleRule: angleRule,
                targetProfitRate: targetProfitRate / 100.0,
                trailingStopDropRate: trailingStopDropRate / 100.0,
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
                minBuyPressure: minBuyPressure,
                maxBidCancellationRate: maxBidCancellationRate,
                maAngleRule: angleRule,
                minVWAPBreakoutPercent: 0.05,
                maxVWAPChasePercent: maxVWAPChasePercent,
                targetProfitRate: targetProfitRate / 100.0,
                trailingStopDropRate: trailingStopDropRate / 100.0,
                stopLossRate: stopLossRate / 100.0,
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
