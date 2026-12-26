// ============================================================================
// 파일명: SimulatedMarketEnvironment.swift
// 생성일시: 2026-12-26 17:02:00
// 설명: 실시간 시세 및 자동매매를 중단하지 않고 주문가능 예수금만 즉시 변경할 수 있는 가상 시장 환경 모듈
// ============================================================================

import Foundation

/// 장중 가상 시세 수급 국면(Market Regime) 열거형
private enum SimulatedMarketRegime: CaseIterable {
    case consolidation
    case accumulationBreakout
    case momentumSurge
    case healthyPullback
    case sellWallAttack
    case panicFlush
}

/// 종목별 동적 시세 상태 추적 구조체
private struct SymbolSimulationState {
    var currentPrice: Int
    var anchorPrice: Int
    var regime: SimulatedMarketRegime
    var remainingRegimeTicks: Int
    var volatilityFactor: Double
    var driftBias: Double
}

/// 휴장일 백테스트 및 리플레이용 고변동성·다국면 가상 시장 환경 상태 관리 액터
actor SimulatedMarketEnvironment {
    private var depositAmount: Int
    private var holdings: [String: HoldingPosition] = [:]
    private var symbolStates: [String: SymbolSimulationState] = [:]
    private var dbReferencePrices: [String: Int] = [:]
    private var resolvedNames: [String: String] = [:]
    private var globalStepCounter: Int = 0
    private let simulationStartEpoch: TimeInterval
    
    init(initialDeposit: Int = 10_000_000) {
        self.depositAmount = initialDeposit
        self.simulationStartEpoch = Date().timeIntervalSince1970 - 1800
    }
    
    /// 실행 중인 시뮬레이션의 보유 종목·시세는 그대로 유지하면서 주문가능 예수금만 즉시 변경하는 메서드
    func updateDepositAmount(_ newDeposit: Int) {
        self.depositAmount = max(0, newDeposit)
    }
    
    /// 바스켓 종목 목록에 맞춰 로컬 전 종목 DB(LocalStockMasterDatabase)의 실제 전일 종가(lastPrice)와 종목명을 출발 기준가로 설정하는 메서드
    func prepareSymbols(_ symbols: [String]) async {
        let dbRecord = await LocalStockMasterDatabase.shared.loadRecord()
        let dbMap: [String: StockSearchItem] = Dictionary(
            uniqueKeysWithValues: (dbRecord?.items ?? []).map { ($0.symbol, $0) }
        )
        
        let initialRegimes: [SimulatedMarketRegime] = [
            .accumulationBreakout,
            .consolidation,
            .momentumSurge,
            .healthyPullback,
            .sellWallAttack
        ]
        
        for (idx, symbol) in symbols.enumerated() {
            if let dbItem = dbMap[symbol] {
                if !dbItem.name.isEmpty {
                    resolvedNames[symbol] = dbItem.name
                }
                if dbItem.lastPrice > 0 {
                    dbReferencePrices[symbol] = dbItem.lastPrice
                }
            }
            
            let anchor = dbReferencePrices[symbol] ?? 50_000
            if symbolStates[symbol] == nil {
                let initialRegime = initialRegimes[idx % initialRegimes.count]
                symbolStates[symbol] = SymbolSimulationState(
                    currentPrice: anchor,
                    anchorPrice: anchor,
                    regime: initialRegime,
                    remainingRegimeTicks: Int.random(in: 18...36),
                    volatilityFactor: Double.random(in: 0.85...1.45),
                    driftBias: 0.0
                )
            } else if var existing = symbolStates[symbol], existing.anchorPrice != anchor {
                existing.anchorPrice = anchor
                existing.currentPrice = anchor
                symbolStates[symbol] = existing
            }
        }
    }
    
    /// 6가지 수급 국면 전환과 랜덤 워크 모멘텀을 결합해 윗꼬리·아래꼬리 및 호가벽이 살아있는 틱을 생성하는 메서드
    func generateNextTick(for symbol: String) -> MarketTickSnapshot {
        globalStepCounter += 1
        let virtualTimestamp = Date(timeIntervalSince1970: simulationStartEpoch + Double(globalStepCounter * 7))
        
        let fallback = dbReferencePrices[symbol] ?? 50_000
        var state = symbolStates[symbol] ?? SymbolSimulationState(
            currentPrice: fallback,
            anchorPrice: fallback,
            regime: .consolidation,
            remainingRegimeTicks: 20,
            volatilityFactor: 1.0,
            driftBias: 0.0
        )
        
        state.remainingRegimeTicks -= 1
        if state.remainingRegimeTicks <= 0 {
            state.regime = pickNextRegime(after: state.regime, currentPrice: state.currentPrice, anchorPrice: state.anchorPrice)
            state.remainingRegimeTicks = durationForRegime(state.regime)
        }
        
        let tickUnit = resolveTickUnit(price: state.currentPrice)
        let (tickDelta, isBuy, bidVol, askVol, tradeVol) = sampleRegimeDynamics(
            regime: state.regime,
            volatility: state.volatilityFactor
        )
        
        let deviationRatio = Double(state.currentPrice - state.anchorPrice) / Double(max(1, state.anchorPrice))
        var elasticAdjust = 0
        if deviationRatio > 0.16 {
            elasticAdjust = -Int.random(in: 1...3)
        } else if deviationRatio < -0.16 {
            elasticAdjust = Int.random(in: 1...3)
        }
        
        let totalTickMove = tickDelta + elasticAdjust
        let nextPrice = max(tickUnit, state.currentPrice + (totalTickMove * tickUnit))
        state.currentPrice = nextPrice
        symbolStates[symbol] = state
        
        if var existingHolding = holdings[symbol] {
            existingHolding.currentPrice = nextPrice
            holdings[symbol] = existingHolding
        }
        
        return MarketTickSnapshot(
            symbol: symbol,
            timestamp: virtualTimestamp,
            currentPrice: nextPrice,
            volume: tradeVol,
            isBuyExecution: isBuy,
            totalBidVolume: bidVol,
            totalAskVolume: askVol,
            bestBidPrice: nextPrice,
            bestAskPrice: nextPrice + tickUnit
        )
    }


    private func pickNextRegime(
        after current: SimulatedMarketRegime,
        currentPrice: Int,
        anchorPrice: Int
    ) -> SimulatedMarketRegime {
        let ratio = Double(currentPrice) / Double(max(1, anchorPrice))
        if ratio > 1.12 {
            return Bool.random() ? .sellWallAttack : .healthyPullback
        }
        if ratio < 0.90 {
            return Bool.random() ? .accumulationBreakout : .consolidation
        }
        
        switch current {
        case .consolidation:
            return [.accumulationBreakout, .accumulationBreakout, .healthyPullback, .sellWallAttack].randomElement()!
        case .accumulationBreakout:
            return [.momentumSurge, .momentumSurge, .healthyPullback, .consolidation].randomElement()!
        case .momentumSurge:
            return [.healthyPullback, .sellWallAttack, .panicFlush].randomElement()!
        case .healthyPullback:
            return [.accumulationBreakout, .momentumSurge, .consolidation].randomElement()!
        case .sellWallAttack:
            return [.panicFlush, .healthyPullback, .consolidation].randomElement()!
        case .panicFlush:
            return [.consolidation, .accumulationBreakout].randomElement()!
        }
    }
    
    private func durationForRegime(_ regime: SimulatedMarketRegime) -> Int {
        switch regime {
        case .consolidation: return Int.random(in: 15...28)
        case .accumulationBreakout: return Int.random(in: 18...32)
        case .momentumSurge: return Int.random(in: 12...24)
        case .healthyPullback: return Int.random(in: 10...18)
        case .sellWallAttack: return Int.random(in: 10...18)
        case .panicFlush: return Int.random(in: 8...15)
        }
    }
    
    private func sampleRegimeDynamics(
        regime: SimulatedMarketRegime,
        volatility: Double
    ) -> (tickDelta: Int, isBuy: Bool, bidVol: Int, askVol: Int, tradeVol: Int) {
        let scale = max(1, Int(volatility.rounded()))
        
        switch regime {
        case .consolidation:
            let delta = [-2, -1, 0, 0, 1, 2].randomElement()!
            let isBuy = delta >= 0 ? (Double.random(in: 0...1) < 0.58) : false
            return (delta, isBuy, Int.random(in: 24_000...38_000), Int.random(in: 22_000...36_000), Int.random(in: 20...140))
        case .accumulationBreakout:
            let delta = [-1, 0, 1, 1, 2, 3].randomElement()! * scale
            let isBuy = Double.random(in: 0...1) < 0.78
            return (delta, isBuy, Int.random(in: 52_000...82_000), Int.random(in: 18_000...28_000), Int.random(in: 80...420))
        case .momentumSurge:
            let delta = [-1, 1, 2, 3, 4, 5].randomElement()! * scale
            let isBuy = Double.random(in: 0...1) < 0.86
            return (delta, isBuy, Int.random(in: 68_000...115_000), Int.random(in: 20_000...34_000), Int.random(in: 250...1_200))
        case .healthyPullback:
            let delta = [-3, -2, -1, 0, 1].randomElement()! * scale
            let isBuy = Double.random(in: 0...1) < 0.44
            return (delta, isBuy, Int.random(in: 34_000...48_000), Int.random(in: 28_000...42_000), Int.random(in: 50...260))
        case .sellWallAttack:
            let delta = [-3, -2, -1, 0, 1].randomElement()! * scale
            let isBuy = Double.random(in: 0...1) < 0.34
            return (delta, isBuy, Int.random(in: 18_000...26_000), Int.random(in: 58_000...92_000), Int.random(in: 120...550))
        case .panicFlush:
            let delta = [-5, -4, -3, -2, -1, 1].randomElement()! * scale
            let isBuy = Double.random(in: 0...1) < 0.22
            return (delta, isBuy, Int.random(in: 12_000...20_000), Int.random(in: 48_000...85_000), Int.random(in: 300...1_400))
        }
    }
    
    func executeSimulatedOrder(_ request: OrderRequest) -> OrderResult {
        let statePrice = symbolStates[request.symbol]?.currentPrice ?? dbReferencePrices[request.symbol] ?? 50_000
        let executionPrice = request.price > 0 ? request.price : statePrice
        let totalAmount = executionPrice * request.quantity
        let displayName = resolvedNames[request.symbol] ?? request.symbol
        
        switch request.side {
        case .buy:
            guard depositAmount >= totalAmount else {
                return OrderResult(
                    isSuccess: false,
                    orderNumber: nil,
                    symbol: request.symbol,
                    side: .buy,
                    executedQuantity: 0,
                    executedPrice: executionPrice,
                    message: "[시뮬레이션] 가상 예수금 부족"
                )
            }
            depositAmount -= totalAmount
            if let existing = holdings[request.symbol] {
                let newQty = existing.quantity + request.quantity
                let newAvg = (existing.totalPurchaseAmount + totalAmount) / newQty
                holdings[request.symbol] = HoldingPosition(
                    symbol: request.symbol,
                    symbolName: displayName,
                    quantity: newQty,
                    averageBuyPrice: newAvg,
                    currentPrice: executionPrice
                )
            } else {
                holdings[request.symbol] = HoldingPosition(
                    symbol: request.symbol,
                    symbolName: displayName,
                    quantity: request.quantity,
                    averageBuyPrice: executionPrice,
                    currentPrice: executionPrice
                )
            }
            return OrderResult(
                isSuccess: true,
                orderNumber: "SIM-\(Int.random(in: 100000...999999))",
                symbol: request.symbol,
                side: .buy,
                executedQuantity: request.quantity,
                executedPrice: executionPrice,
                message: "[시뮬레이션] 가상 매수 체결 완료"
            )
            
        case .sell:
            guard let existing = holdings[request.symbol], existing.quantity >= request.quantity else {
                return OrderResult(
                    isSuccess: false,
                    orderNumber: nil,
                    symbol: request.symbol,
                    side: .sell,
                    executedQuantity: 0,
                    executedPrice: executionPrice,
                    message: "[시뮬레이션] 매도 가능 잔고 부족"
                )
            }
            
            let estimatedCost = Int(Double(totalAmount) * TradeCostCalculator.defaultRoundTripCostRate)
            depositAmount += (totalAmount - estimatedCost)
            
            let remainingQty = existing.quantity - request.quantity
            if remainingQty > 0 {
                holdings[request.symbol] = HoldingPosition(
                    symbol: existing.symbol,
                    symbolName: existing.symbolName,
                    quantity: remainingQty,
                    averageBuyPrice: existing.averageBuyPrice,
                    currentPrice: executionPrice
                )
            } else {
                holdings.removeValue(forKey: request.symbol)
            }
            return OrderResult(
                isSuccess: true,
                orderNumber: "SIM-\(Int.random(in: 100000...999999))",
                symbol: request.symbol,
                side: .sell,
                executedQuantity: request.quantity,
                executedPrice: executionPrice,
                message: "[시뮬레이션] 가상 매도 체결 완료"
            )
        }
    }
    
    func getSimulatedAccountSummary() -> AccountSummary {
        let activeHoldings = Array(holdings.values).sorted { $0.symbol < $1.symbol }
        let totalPurchase = activeHoldings.reduce(0) { $0 + $1.totalPurchaseAmount }
        let totalEval = activeHoldings.reduce(0) { $0 + $1.totalEvaluationAmount }
        let totalPnl = totalEval - totalPurchase
        let totalRate = totalPurchase > 0 ? (Double(totalPnl) / Double(totalPurchase)) * 100.0 : 0.0
        
        return AccountSummary(
            depositAmount: depositAmount,
            totalPurchaseAmount: totalPurchase,
            totalEvaluationAmount: totalEval,
            totalProfitLossAmount: totalPnl,
            totalProfitLossRate: totalRate,
            holdings: activeHoldings
        )
    }
    
    private func resolveTickUnit(price: Int) -> Int {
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
}

