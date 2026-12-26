// ============================================================================
// 파일명: StrategyPreset.swift
// 설명: 이동평균선 각도, 주가방어력, 매도벽 방어 및 매매심리 필터(과열 추격 방지·투매 선제 청산)를 포함하는 프리셋 모델 모듈
// 변경이력:
// 1. 2026-12-26 18:10, 기본 균형형 프리셋의 일일 손실한도 기본값을 150,000원으로 하향 조정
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
    
    var minBidAskRatio: Double
    var minBuyPressure: Double
    var minDefenseScore: Double
    var maxBidCancellationRate: Double
    var targetProfitRate: Double
    var trailingStopDropRate: Double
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
        minBidAskRatio: Double,
        minBuyPressure: Double,
        minDefenseScore: Double,
        maxBidCancellationRate: Double,
        targetProfitRate: Double,
        trailingStopDropRate: Double,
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
        self.minBidAskRatio = minBidAskRatio
        self.minBuyPressure = minBuyPressure
        self.minDefenseScore = minDefenseScore
        self.maxBidCancellationRate = maxBidCancellationRate
        self.targetProfitRate = targetProfitRate
        self.trailingStopDropRate = trailingStopDropRate
        self.stopLossRate = stopLossRate
        self.useSellWallExit = useSellWallExit
        self.maxSellToBuyWallRatio = maxSellToBuyWallRatio
        self.useSentimentOverheatBlock = useSentimentOverheatBlock
        self.maxEntrySentimentScore = maxEntrySentimentScore
        self.useSentimentPanicExit = useSentimentPanicExit
        self.minExitSentimentScore = minExitSentimentScore
    }
    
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
        minBidAskRatio = try container.decode(Double.self, forKey: .minBidAskRatio)
        minBuyPressure = try container.decode(Double.self, forKey: .minBuyPressure)
        minDefenseScore = try container.decode(Double.self, forKey: .minDefenseScore)
        maxBidCancellationRate = try container.decode(Double.self, forKey: .maxBidCancellationRate)
        targetProfitRate = try container.decode(Double.self, forKey: .targetProfitRate)
        trailingStopDropRate = try container.decode(Double.self, forKey: .trailingStopDropRate)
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
            minBidAskRatio: 1.50,
            minBuyPressure: 0.65,
            minDefenseScore: 0.70,
            maxBidCancellationRate: 0.25,
            targetProfitRate: 1.50,
            trailingStopDropRate: 0.40,
            stopLossRate: -0.80,
            useSellWallExit: true,
            maxSellToBuyWallRatio: 2.5,
            useSentimentOverheatBlock: true,
            maxEntrySentimentScore: 88,
            useSentimentPanicExit: true,
            minExitSentimentScore: 20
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
            minBidAskRatio: 1.80,
            minBuyPressure: 0.75,
            minDefenseScore: 0.75,
            maxBidCancellationRate: 0.20,
            targetProfitRate: 1.20,
            trailingStopDropRate: 0.30,
            stopLossRate: -0.60,
            useSellWallExit: true,
            maxSellToBuyWallRatio: 2.0,
            useSentimentOverheatBlock: true,
            maxEntrySentimentScore: 92,
            useSentimentPanicExit: true,
            minExitSentimentScore: 22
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
            minBidAskRatio: 1.40,
            minBuyPressure: 0.60,
            minDefenseScore: 0.65,
            maxBidCancellationRate: 0.25,
            targetProfitRate: 2.20,
            trailingStopDropRate: 0.50,
            stopLossRate: -1.00,
            useSellWallExit: true,
            maxSellToBuyWallRatio: 3.0,
            useSentimentOverheatBlock: true,
            maxEntrySentimentScore: 85,
            useSentimentPanicExit: true,
            minExitSentimentScore: 18
        )
    ]
}
