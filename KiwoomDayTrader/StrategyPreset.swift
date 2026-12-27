// [블럭 1/2]
// ============================================================================
// 파일명: StrategyPreset.swift
// 설명: 이동평균선 각도, 주가방어력, 매매심리 필터, 매도벽 방어 및 모든 개별 진입·청산 조건 On/Off 스위치를 저장하는 프리셋 모델 모듈
// 변경이력:
// 1. 2026-12-26 18:10, 기본 균형형 프리셋의 일일 손실한도 기본값을 150,000원으로 하향 조정
// 2. 2026-12-27 16:25, 모든 매수·매도 조건별 On/Off 스위치 상태(useBidAskRatio, useBuyPressure, useDefenseScore, useBidCancellation, useTrailingProfit, useStopLoss) 추가
// ============================================================================

import Foundation

/// 사용자 정의 및 기본 제공 전략 파라미터 프리셋 모델
nonisolated struct StrategyPreset: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    var name: String
    
    var maxBudgetPerSymbol: Int
    var dailyLossLimit: Int
    var preventMarginTrading: Bool
    
    var useMA3: Bool
    var minAngleMA3: Double
    var useMA5: Bool
    var minAngleMA5: Double
    var useMA20: Bool
    var minAngleMA20: Double
    
    var useBidAskRatio: Bool
    var minBidAskRatio: Double
    var useBuyPressure: Bool
    var minBuyPressure: Double
    var useDefenseScore: Bool
    var minDefenseScore: Double
    var useBidCancellation: Bool
    var maxBidCancellationRate: Double
    
    var useTrailingProfit: Bool
    var targetProfitRate: Double
    var trailingStopDropRate: Double
    var useStopLoss: Bool
    var stopLossRate: Double
    
    var useSellWallExit: Bool
    var maxSellToBuyWallRatio: Double
    
    var useSentimentOverheatBlock: Bool
    var maxEntrySentimentScore: Int
    var useSentimentPanicExit: Bool
    var minExitSentimentScore: Int
    
    init(
        id: UUID,
        name: String,
        maxBudgetPerSymbol: Int,
        dailyLossLimit: Int,
        preventMarginTrading: Bool,
        useMA3: Bool,
        minAngleMA3: Double,
        useMA5: Bool,
        minAngleMA5: Double,
        useMA20: Bool,
        minAngleMA20: Double,
        useBidAskRatio: Bool = true,
        minBidAskRatio: Double,
        useBuyPressure: Bool = true,
        minBuyPressure: Double,
        useDefenseScore: Bool = true,
        minDefenseScore: Double,
        useBidCancellation: Bool = true,
        maxBidCancellationRate: Double,
        useTrailingProfit: Bool = true,
        targetProfitRate: Double,
        trailingStopDropRate: Double,
        useStopLoss: Bool = true,
        stopLossRate: Double,
        useSellWallExit: Bool = true,
        maxSellToBuyWallRatio: Double = 2.5,
        useSentimentOverheatBlock: Bool = true,
        maxEntrySentimentScore: Int = 88,
        useSentimentPanicExit: Bool = true,
        minExitSentimentScore: Int = 20
    ) {
        self.id = id
        self.name = name
        self.maxBudgetPerSymbol = maxBudgetPerSymbol
        self.dailyLossLimit = dailyLossLimit
        self.preventMarginTrading = preventMarginTrading
        self.useMA3 = useMA3
        self.minAngleMA3 = minAngleMA3
        self.useMA5 = useMA5
        self.minAngleMA5 = minAngleMA5
        self.useMA20 = useMA20
        self.minAngleMA20 = minAngleMA20
        self.useBidAskRatio = useBidAskRatio
        self.minBidAskRatio = minBidAskRatio
        self.useBuyPressure = useBuyPressure
        self.minBuyPressure = minBuyPressure
        self.useDefenseScore = useDefenseScore
        self.minDefenseScore = minDefenseScore
        self.useBidCancellation = useBidCancellation
        self.maxBidCancellationRate = maxBidCancellationRate
        self.useTrailingProfit = useTrailingProfit
        self.targetProfitRate = targetProfitRate
        self.trailingStopDropRate = trailingStopDropRate
        self.useStopLoss = useStopLoss
        self.stopLossRate = stopLossRate
        self.useSellWallExit = useSellWallExit
        self.maxSellToBuyWallRatio = maxSellToBuyWallRatio
        self.useSentimentOverheatBlock = useSentimentOverheatBlock
        self.maxEntrySentimentScore = maxEntrySentimentScore
        self.useSentimentPanicExit = useSentimentPanicExit
        self.minExitSentimentScore = minExitSentimentScore
    }
    // [블럭 2/2]
        /// 구버전 JSON 백업 파일에서 새 필드가 누락된 경우에도 안전하게 기본값으로 디코딩하는 생성자
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(UUID.self, forKey: .id)
            name = try container.decode(String.self, forKey: .name)
            maxBudgetPerSymbol = try container.decode(Int.self, forKey: .maxBudgetPerSymbol)
            dailyLossLimit = try container.decode(Int.self, forKey: .dailyLossLimit)
            preventMarginTrading = try container.decode(Bool.self, forKey: .preventMarginTrading)
            useMA3 = try container.decode(Bool.self, forKey: .useMA3)
            minAngleMA3 = try container.decode(Double.self, forKey: .minAngleMA3)
            useMA5 = try container.decode(Bool.self, forKey: .useMA5)
            minAngleMA5 = try container.decode(Double.self, forKey: .minAngleMA5)
            useMA20 = try container.decode(Bool.self, forKey: .useMA20)
            minAngleMA20 = try container.decode(Double.self, forKey: .minAngleMA20)
            useBidAskRatio = try container.decodeIfPresent(Bool.self, forKey: .useBidAskRatio) ?? true
            minBidAskRatio = try container.decode(Double.self, forKey: .minBidAskRatio)
            useBuyPressure = try container.decodeIfPresent(Bool.self, forKey: .useBuyPressure) ?? true
            minBuyPressure = try container.decode(Double.self, forKey: .minBuyPressure)
            useDefenseScore = try container.decodeIfPresent(Bool.self, forKey: .useDefenseScore) ?? true
            minDefenseScore = try container.decode(Double.self, forKey: .minDefenseScore)
            useBidCancellation = try container.decodeIfPresent(Bool.self, forKey: .useBidCancellation) ?? true
            maxBidCancellationRate = try container.decode(Double.self, forKey: .maxBidCancellationRate)
            useTrailingProfit = try container.decodeIfPresent(Bool.self, forKey: .useTrailingProfit) ?? true
            targetProfitRate = try container.decode(Double.self, forKey: .targetProfitRate)
            trailingStopDropRate = try container.decode(Double.self, forKey: .trailingStopDropRate)
            useStopLoss = try container.decodeIfPresent(Bool.self, forKey: .useStopLoss) ?? true
            stopLossRate = try container.decode(Double.self, forKey: .stopLossRate)
            useSellWallExit = try container.decodeIfPresent(Bool.self, forKey: .useSellWallExit) ?? true
            maxSellToBuyWallRatio = try container.decodeIfPresent(Double.self, forKey: .maxSellToBuyWallRatio) ?? 2.5
            useSentimentOverheatBlock = try container.decodeIfPresent(Bool.self, forKey: .useSentimentOverheatBlock) ?? true
            maxEntrySentimentScore = try container.decodeIfPresent(Int.self, forKey: .maxEntrySentimentScore) ?? 88
            useSentimentPanicExit = try container.decodeIfPresent(Bool.self, forKey: .useSentimentPanicExit) ?? true
            minExitSentimentScore = try container.decodeIfPresent(Int.self, forKey: .minExitSentimentScore) ?? 20
        }
        
        /// 앱 최초 실행 시 제공되는 기본 추천 프리셋 3종
        static let defaultPresets: [StrategyPreset] = [
            StrategyPreset(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
                name: "기본 균형형 (MA20 0° 이상 + 방어력)",
                maxBudgetPerSymbol: 1_000_000,
                dailyLossLimit: 150_000,
                preventMarginTrading: true,
                useMA3: false, minAngleMA3: 10.0,
                useMA5: false, minAngleMA5: 10.0,
                useMA20: true, minAngleMA20: 0.0,
                useBidAskRatio: true, minBidAskRatio: 1.50,
                useBuyPressure: true, minBuyPressure: 0.65,
                useDefenseScore: true, minDefenseScore: 0.70,
                useBidCancellation: true, maxBidCancellationRate: 0.25,
                useTrailingProfit: true, targetProfitRate: 1.50, trailingStopDropRate: 0.40,
                useStopLoss: true, stopLossRate: -0.80,
                useSellWallExit: true, maxSellToBuyWallRatio: 2.5,
                useSentimentOverheatBlock: true, maxEntrySentimentScore: 88,
                useSentimentPanicExit: true, minExitSentimentScore: 20
            ),
            StrategyPreset(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
                name: "초단타 급등 돌파형 (MA3 가파른 상승)",
                maxBudgetPerSymbol: 1_000_000,
                dailyLossLimit: 250_000,
                preventMarginTrading: true,
                useMA3: true, minAngleMA3: 18.0,
                useMA5: true, minAngleMA5: 12.0,
                useMA20: false, minAngleMA20: 5.0,
                useBidAskRatio: true, minBidAskRatio: 1.80,
                useBuyPressure: true, minBuyPressure: 0.75,
                useDefenseScore: true, minDefenseScore: 0.75,
                useBidCancellation: true, maxBidCancellationRate: 0.20,
                useTrailingProfit: true, targetProfitRate: 1.20, trailingStopDropRate: 0.30,
                useStopLoss: true, stopLossRate: -0.60,
                useSellWallExit: true, maxSellToBuyWallRatio: 2.0,
                useSentimentOverheatBlock: true, maxEntrySentimentScore: 92,
                useSentimentPanicExit: true, minExitSentimentScore: 22
            ),
            StrategyPreset(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
                name: "정배열 추세 추종형 (MA5·MA20 우상향)",
                maxBudgetPerSymbol: 1_500_000,
                dailyLossLimit: 400_000,
                preventMarginTrading: true,
                useMA3: false, minAngleMA3: 10.0,
                useMA5: true, minAngleMA5: 8.0,
                useMA20: true, minAngleMA20: 5.0,
                useBidAskRatio: true, minBidAskRatio: 1.40,
                useBuyPressure: true, minBuyPressure: 0.60,
                useDefenseScore: true, minDefenseScore: 0.65,
                useBidCancellation: true, maxBidCancellationRate: 0.25,
                useTrailingProfit: true, targetProfitRate: 2.20, trailingStopDropRate: 0.50,
                useStopLoss: true, stopLossRate: -1.00,
                useSellWallExit: true, maxSellToBuyWallRatio: 3.0,
                useSentimentOverheatBlock: true, maxEntrySentimentScore: 85,
                useSentimentPanicExit: true, minExitSentimentScore: 18
            )
        ]
    }
