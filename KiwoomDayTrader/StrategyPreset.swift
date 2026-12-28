// [블럭 1/3]
// ============================================================================
// 파일명: StrategyPreset.swift
// 설명: 이동평균선 각도, 3분봉 20MA 상단, 파동 고점·눌림목, 본전 청산(Break-Even Stop), 호가·수급 필터 및 시간대 변곡 변수를 저장하는 프리셋 모델 모듈
// 변경이력:
// 1. 2026-12-26 18:10, 기본 균형형 프리셋의 일일 손실한도 기본값을 150,000원으로 하향 조정
// 2. 2026-12-27 16:25, 모든 매수·매도 조건별 On/Off 스위치 상태(useBidAskRatio, useBuyPressure, useDefenseScore, useBidCancellation, useTrailingProfit, useStopLoss) 추가
// 3. 2026-12-28 22:50, 30건 로드맵 기반 실전 필터 변수(3분봉 20MA 상단, 파동 고점·눌림목, 본전 청산, 재진입 쿨다운, 매도벽·지지잔량 배수, 시간대 변곡, 신용제외) 및 신규 기본 프리셋 3종(단타익절·테마방어·인버스전용) 추가
// ============================================================================

import Foundation

/// 사용자 정의 및 기본 제공 전략 파라미터 프리셋 모델
nonisolated struct StrategyPreset: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    var name: String
    
    var maxBudgetPerSymbol: Int
    var dailyLossLimit: Int
    var preventMarginTrading: Bool
    var excludeCreditLimitExceeded: Bool
    
    // 이동평균선 각도 필터
    var useMA3: Bool
    var minAngleMA3: Double
    var useMA5: Bool
    var minAngleMA5: Double
    var useMA20: Bool
    var minAngleMA20: Double
    
    // 3분봉 20이평 상단 정배열 및 이격 한도 (2번 · 12번 메모)
    var useAbove3MinMA20: Bool
    var maxMA20DeviationPercent: Double
    
    // 파동 고점 차단 & 강한 매수세 예외 돌파 (3번 · 5번 메모)
    var useWavePeakGuard: Bool
    var maxEntryWavePosition: Double
    var exceptionMinBuyPressure: Double
    var exceptionMinVolumeRatio: Double
    
    // 거래량 스파이크 후 3~4봉 눌림목 확인 & 당일 고점 장시간 횡보 차단 (16번 · 17번 메모)
    var usePullbackAfterSpike: Bool
    var pullbackConfirmBars: Int
    var useHighSidewaysGuard: Bool
    var maxHighSidewaysBars: Int
    
    // 호가·체결 미시구조 및 프로그램 수급 필터 (13번 · 14번 · 15번 메모)
    var useBidAskRatio: Bool
    var minBidAskRatio: Double
    var useBuyPressure: Bool
    var minBuyPressure: Double
    var useDefenseScore: Bool
    var minDefenseScore: Double
    var useBidCancellation: Bool
    var maxBidCancellationRate: Double
    var useBreakEvenSellWallGuard: Bool
    var maxBreakEvenSellWallMultiple: Double
    var minBidSupportMultiple: Double
    var useProgramNetSellGuard: Bool
    
    // 장중 시간대별 지수 동조화 및 오전·오후 변곡 경계 가드 (6번 메모)
    var useTimeBasedIndexCoupling: Bool
    var indexCouplingStartHour: Int
    var indexCouplingStartMinute: Int
    var useMorningCautionWindow: Bool
    var useAfternoonCautionWindow: Bool
    
    // 익절 · 본전 청산(Break-Even Stop) · 손절 · 재진입 쿨다운 (4번 · 18번 메모)
    var useTrailingProfit: Bool
    var targetProfitRate: Double
    var trailingStopDropRate: Double
    var useBreakEvenStop: Bool
    var breakEvenArmProfitRate: Double
    var reentryCooldownMinutes: Int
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
        excludeCreditLimitExceeded: Bool = false,
        useMA3: Bool,
        minAngleMA3: Double,
        useMA5: Bool,
        minAngleMA5: Double,
        useMA20: Bool,
        minAngleMA20: Double,
        useAbove3MinMA20: Bool = true,
        maxMA20DeviationPercent: Double = 2.5,
        useWavePeakGuard: Bool = true,
        maxEntryWavePosition: Double = 0.80,
        exceptionMinBuyPressure: Double = 0.80,
        exceptionMinVolumeRatio: Double = 2.0,
        usePullbackAfterSpike: Bool = true,
        pullbackConfirmBars: Int = 3,
        useHighSidewaysGuard: Bool = true,
        maxHighSidewaysBars: Int = 6,
        useBidAskRatio: Bool = true,
        minBidAskRatio: Double,
        useBuyPressure: Bool = true,
        minBuyPressure: Double,
        useDefenseScore: Bool = true,
        minDefenseScore: Double,
        useBidCancellation: Bool = true,
        maxBidCancellationRate: Double,
        useBreakEvenSellWallGuard: Bool = true,
        maxBreakEvenSellWallMultiple: Double = 2.5,
        minBidSupportMultiple: Double = 5.0,
        useProgramNetSellGuard: Bool = true,
        useTimeBasedIndexCoupling: Bool = true,
        indexCouplingStartHour: Int = 9,
        indexCouplingStartMinute: Int = 40,
        useMorningCautionWindow: Bool = true,
        useAfternoonCautionWindow: Bool = true,
        useTrailingProfit: Bool = true,
        targetProfitRate: Double,
        trailingStopDropRate: Double,
        useBreakEvenStop: Bool = true,
        breakEvenArmProfitRate: Double = 0.25,
        reentryCooldownMinutes: Int = 3,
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
        self.excludeCreditLimitExceeded = excludeCreditLimitExceeded
        self.useMA3 = useMA3
        self.minAngleMA3 = minAngleMA3
        self.useMA5 = useMA5
        self.minAngleMA5 = minAngleMA5
        self.useMA20 = useMA20
        self.minAngleMA20 = minAngleMA20
        self.useAbove3MinMA20 = useAbove3MinMA20
        self.maxMA20DeviationPercent = maxMA20DeviationPercent
        self.useWavePeakGuard = useWavePeakGuard
        self.maxEntryWavePosition = maxEntryWavePosition
        self.exceptionMinBuyPressure = exceptionMinBuyPressure
        self.exceptionMinVolumeRatio = exceptionMinVolumeRatio
        self.usePullbackAfterSpike = usePullbackAfterSpike
        self.pullbackConfirmBars = pullbackConfirmBars
        self.useHighSidewaysGuard = useHighSidewaysGuard
        self.maxHighSidewaysBars = maxHighSidewaysBars
        self.useBidAskRatio = useBidAskRatio
        self.minBidAskRatio = minBidAskRatio
        self.useBuyPressure = useBuyPressure
        self.minBuyPressure = minBuyPressure
        self.useDefenseScore = useDefenseScore
        self.minDefenseScore = minDefenseScore
        self.useBidCancellation = useBidCancellation
        self.maxBidCancellationRate = maxBidCancellationRate
        self.useBreakEvenSellWallGuard = useBreakEvenSellWallGuard
        self.maxBreakEvenSellWallMultiple = maxBreakEvenSellWallMultiple
        self.minBidSupportMultiple = minBidSupportMultiple
        self.useProgramNetSellGuard = useProgramNetSellGuard
        self.useTimeBasedIndexCoupling = useTimeBasedIndexCoupling
        self.indexCouplingStartHour = indexCouplingStartHour
        self.indexCouplingStartMinute = indexCouplingStartMinute
        self.useMorningCautionWindow = useMorningCautionWindow
        self.useAfternoonCautionWindow = useAfternoonCautionWindow
        self.useTrailingProfit = useTrailingProfit
        self.targetProfitRate = targetProfitRate
        self.trailingStopDropRate = trailingStopDropRate
        self.useBreakEvenStop = useBreakEvenStop
        self.breakEvenArmProfitRate = breakEvenArmProfitRate
        self.reentryCooldownMinutes = reentryCooldownMinutes
        self.useStopLoss = useStopLoss
        self.stopLossRate = stopLossRate
        self.useSellWallExit = useSellWallExit
        self.maxSellToBuyWallRatio = maxSellToBuyWallRatio
        self.useSentimentOverheatBlock = useSentimentOverheatBlock
        self.maxEntrySentimentScore = maxEntrySentimentScore
        self.useSentimentPanicExit = useSentimentPanicExit
        self.minExitSentimentScore = minExitSentimentScore
    }
    // [블럭 2/3]
    /// 구버전 JSON 백업 및 기존 저장 레코드에서 새 필드가 누락된 경우에도 안전하게 기본값으로 디코딩하는 생성자
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        maxBudgetPerSymbol = try container.decode(Int.self, forKey: .maxBudgetPerSymbol)
        dailyLossLimit = try container.decode(Int.self, forKey: .dailyLossLimit)
        preventMarginTrading = try container.decode(Bool.self, forKey: .preventMarginTrading)
        excludeCreditLimitExceeded = try container.decodeIfPresent(Bool.self, forKey: .excludeCreditLimitExceeded) ?? false
        useMA3 = try container.decode(Bool.self, forKey: .useMA3)
        minAngleMA3 = try container.decode(Double.self, forKey: .minAngleMA3)
        useMA5 = try container.decode(Bool.self, forKey: .useMA5)
        minAngleMA5 = try container.decode(Double.self, forKey: .minAngleMA5)
        useMA20 = try container.decode(Bool.self, forKey: .useMA20)
        minAngleMA20 = try container.decode(Double.self, forKey: .minAngleMA20)
        useAbove3MinMA20 = try container.decodeIfPresent(Bool.self, forKey: .useAbove3MinMA20) ?? true
        maxMA20DeviationPercent = try container.decodeIfPresent(Double.self, forKey: .maxMA20DeviationPercent) ?? 2.5
        useWavePeakGuard = try container.decodeIfPresent(Bool.self, forKey: .useWavePeakGuard) ?? true
        maxEntryWavePosition = try container.decodeIfPresent(Double.self, forKey: .maxEntryWavePosition) ?? 0.80
        exceptionMinBuyPressure = try container.decodeIfPresent(Double.self, forKey: .exceptionMinBuyPressure) ?? 0.80
        exceptionMinVolumeRatio = try container.decodeIfPresent(Double.self, forKey: .exceptionMinVolumeRatio) ?? 2.0
        usePullbackAfterSpike = try container.decodeIfPresent(Bool.self, forKey: .usePullbackAfterSpike) ?? true
        pullbackConfirmBars = try container.decodeIfPresent(Int.self, forKey: .pullbackConfirmBars) ?? 3
        useHighSidewaysGuard = try container.decodeIfPresent(Bool.self, forKey: .useHighSidewaysGuard) ?? true
        maxHighSidewaysBars = try container.decodeIfPresent(Int.self, forKey: .maxHighSidewaysBars) ?? 6
        useBidAskRatio = try container.decodeIfPresent(Bool.self, forKey: .useBidAskRatio) ?? true
        minBidAskRatio = try container.decode(Double.self, forKey: .minBidAskRatio)
        useBuyPressure = try container.decodeIfPresent(Bool.self, forKey: .useBuyPressure) ?? true
        minBuyPressure = try container.decode(Double.self, forKey: .minBuyPressure)
        useDefenseScore = try container.decodeIfPresent(Bool.self, forKey: .useDefenseScore) ?? true
        minDefenseScore = try container.decode(Double.self, forKey: .minDefenseScore)
        useBidCancellation = try container.decodeIfPresent(Bool.self, forKey: .useBidCancellation) ?? true
        maxBidCancellationRate = try container.decode(Double.self, forKey: .maxBidCancellationRate)
        useBreakEvenSellWallGuard = try container.decodeIfPresent(Bool.self, forKey: .useBreakEvenSellWallGuard) ?? true
        maxBreakEvenSellWallMultiple = try container.decodeIfPresent(Double.self, forKey: .maxBreakEvenSellWallMultiple) ?? 2.5
        minBidSupportMultiple = try container.decodeIfPresent(Double.self, forKey: .minBidSupportMultiple) ?? 5.0
        useProgramNetSellGuard = try container.decodeIfPresent(Bool.self, forKey: .useProgramNetSellGuard) ?? true
        useTimeBasedIndexCoupling = try container.decodeIfPresent(Bool.self, forKey: .useTimeBasedIndexCoupling) ?? true
        indexCouplingStartHour = try container.decodeIfPresent(Int.self, forKey: .indexCouplingStartHour) ?? 9
        indexCouplingStartMinute = try container.decodeIfPresent(Int.self, forKey: .indexCouplingStartMinute) ?? 40
        useMorningCautionWindow = try container.decodeIfPresent(Bool.self, forKey: .useMorningCautionWindow) ?? true
        useAfternoonCautionWindow = try container.decodeIfPresent(Bool.self, forKey: .useAfternoonCautionWindow) ?? true
        useTrailingProfit = try container.decodeIfPresent(Bool.self, forKey: .useTrailingProfit) ?? true
        targetProfitRate = try container.decode(Double.self, forKey: .targetProfitRate)
        trailingStopDropRate = try container.decode(Double.self, forKey: .trailingStopDropRate)
        useBreakEvenStop = try container.decodeIfPresent(Bool.self, forKey: .useBreakEvenStop) ?? true
        breakEvenArmProfitRate = try container.decodeIfPresent(Double.self, forKey: .breakEvenArmProfitRate) ?? 0.25
        reentryCooldownMinutes = try container.decodeIfPresent(Int.self, forKey: .reentryCooldownMinutes) ?? 3
        useStopLoss = try container.decodeIfPresent(Bool.self, forKey: .useStopLoss) ?? true
        stopLossRate = try container.decode(Double.self, forKey: .stopLossRate)
        useSellWallExit = try container.decodeIfPresent(Bool.self, forKey: .useSellWallExit) ?? true
        maxSellToBuyWallRatio = try container.decodeIfPresent(Double.self, forKey: .maxSellToBuyWallRatio) ?? 2.5
        useSentimentOverheatBlock = try container.decodeIfPresent(Bool.self, forKey: .useSentimentOverheatBlock) ?? true
        maxEntrySentimentScore = try container.decodeIfPresent(Int.self, forKey: .maxEntrySentimentScore) ?? 88
        useSentimentPanicExit = try container.decodeIfPresent(Bool.self, forKey: .useSentimentPanicExit) ?? true
        minExitSentimentScore = try container.decodeIfPresent(Int.self, forKey: .minExitSentimentScore) ?? 20
    }
    // [블럭 3/3]
    /// 지수 헤지 · 1배수 인버스 바스켓 전용 기본 프리셋 ID 상수
    static let inverseHedgePresetID = UUID(uuidString: "00000000-0000-0000-0000-000000000006")!
    
    /// 앱 최초 실행 시 제공되는 기본 추천 프리셋 6종 (기존 3종 + 실전 개선 3종)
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
            useAbove3MinMA20: true, maxMA20DeviationPercent: 2.5,
            useBidAskRatio: true, minBidAskRatio: 1.50,
            useBuyPressure: true, minBuyPressure: 0.65,
            useDefenseScore: true, minDefenseScore: 0.70,
            useBidCancellation: true, maxBidCancellationRate: 0.25,
            useTrailingProfit: true, targetProfitRate: 1.50, trailingStopDropRate: 0.40,
            useBreakEvenStop: true, breakEvenArmProfitRate: 0.30, reentryCooldownMinutes: 3,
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
            useAbove3MinMA20: true, maxMA20DeviationPercent: 3.5,
            useBidAskRatio: true, minBidAskRatio: 1.80,
            useBuyPressure: true, minBuyPressure: 0.75,
            useDefenseScore: true, minDefenseScore: 0.75,
            useBidCancellation: true, maxBidCancellationRate: 0.20,
            useTrailingProfit: true, targetProfitRate: 1.20, trailingStopDropRate: 0.30,
            useBreakEvenStop: true, breakEvenArmProfitRate: 0.25, reentryCooldownMinutes: 3,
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
            useAbove3MinMA20: true, maxMA20DeviationPercent: 3.0,
            useBidAskRatio: true, minBidAskRatio: 1.40,
            useBuyPressure: true, minBuyPressure: 0.60,
            useDefenseScore: true, minDefenseScore: 0.65,
            useBidCancellation: true, maxBidCancellationRate: 0.25,
            useTrailingProfit: true, targetProfitRate: 2.20, trailingStopDropRate: 0.50,
            useBreakEvenStop: true, breakEvenArmProfitRate: 0.35, reentryCooldownMinutes: 5,
            useStopLoss: true, stopLossRate: -1.00,
            useSellWallExit: true, maxSellToBuyWallRatio: 3.0,
            useSentimentOverheatBlock: true, maxEntrySentimentScore: 85,
            useSentimentPanicExit: true, minExitSentimentScore: 18
        ),
        StrategyPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!,
            name: "보수적 단타 익절형 (+0.6% 목표 + 본전 방어)",
            maxBudgetPerSymbol: 1_000_000,
            dailyLossLimit: 120_000,
            preventMarginTrading: true,
            excludeCreditLimitExceeded: true,
            useMA3: false, minAngleMA3: 8.0,
            useMA5: true, minAngleMA5: 5.0,
            useMA20: true, minAngleMA20: 0.0,
            useAbove3MinMA20: true, maxMA20DeviationPercent: 2.0,
            useBidAskRatio: true, minBidAskRatio: 1.60,
            useBuyPressure: true, minBuyPressure: 0.70,
            useDefenseScore: true, minDefenseScore: 0.75,
            useBidCancellation: true, maxBidCancellationRate: 0.20,
            useTrailingProfit: true, targetProfitRate: 0.65, trailingStopDropRate: 0.15,
            useBreakEvenStop: true, breakEvenArmProfitRate: 0.25, reentryCooldownMinutes: 4,
            useStopLoss: true, stopLossRate: -0.55,
            useSellWallExit: true, maxSellToBuyWallRatio: 2.0,
            useSentimentOverheatBlock: true, maxEntrySentimentScore: 86,
            useSentimentPanicExit: true, minExitSentimentScore: 22
        ),
        StrategyPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000005")!,
            name: "급등 테마주 방어형 (20MA 상단 필수 + 이격 제한)",
            maxBudgetPerSymbol: 800_000,
            dailyLossLimit: 100_000,
            preventMarginTrading: true,
            excludeCreditLimitExceeded: true,
            useMA3: false, minAngleMA3: 10.0,
            useMA5: true, minAngleMA5: 6.0,
            useMA20: true, minAngleMA20: 2.0,
            useAbove3MinMA20: true, maxMA20DeviationPercent: 1.8,
            useBidAskRatio: true, minBidAskRatio: 1.70,
            useBuyPressure: true, minBuyPressure: 0.75,
            useDefenseScore: true, minDefenseScore: 0.80,
            useBidCancellation: true, maxBidCancellationRate: 0.18,
            useTrailingProfit: true, targetProfitRate: 0.80, trailingStopDropRate: 0.18,
            useBreakEvenStop: true, breakEvenArmProfitRate: 0.25, reentryCooldownMinutes: 5,
            useStopLoss: true, stopLossRate: -0.50,
            useSellWallExit: true, maxSellToBuyWallRatio: 1.8,
            useSentimentOverheatBlock: true, maxEntrySentimentScore: 85,
            useSentimentPanicExit: true, minExitSentimentScore: 25
        ),
        StrategyPreset(
            id: inverseHedgePresetID,
            name: "지수 헤지 · 인버스 전용형 (1배수 KODEX 인버스)",
            maxBudgetPerSymbol: 1_500_000,
            dailyLossLimit: 150_000,
            preventMarginTrading: true,
            excludeCreditLimitExceeded: false,
            useMA3: false, minAngleMA3: 5.0,
            useMA5: true, minAngleMA5: 3.0,
            useMA20: true, minAngleMA20: 0.0,
            useAbove3MinMA20: true, maxMA20DeviationPercent: 2.0,
            useBidAskRatio: true, minBidAskRatio: 1.40,
            useBuyPressure: true, minBuyPressure: 0.65,
            useDefenseScore: true, minDefenseScore: 0.65,
            useBidCancellation: true, maxBidCancellationRate: 0.25,
            useTimeBasedIndexCoupling: false,
            useTrailingProfit: true, targetProfitRate: 0.70, trailingStopDropRate: 0.15,
            useBreakEvenStop: true, breakEvenArmProfitRate: 0.20, reentryCooldownMinutes: 3,
            useStopLoss: true, stopLossRate: -0.50,
            useSellWallExit: true, maxSellToBuyWallRatio: 2.5,
            useSentimentOverheatBlock: false, maxEntrySentimentScore: 95,
            useSentimentPanicExit: false, minExitSentimentScore: 10
        )
    ]
}
