// ============================================================================
// 파일명: MarketParticipantSentiment.swift
// 생성일시: 2026-12-26 00:05:00
// 설명: 실시간 호가·체결 미시구조(공격성·신뢰도·탄력성·긴급성)로 시장참여자의 매매심리 지수(0~100점)를 산출하는 모듈
// ============================================================================

import Foundation

/// 시장참여자 매매심리 5단계 국면 열거형
nonisolated enum MarketSentimentRegime: String, Codable, Sendable {
    case panicSell = "패닉 투매"
    case bearishCaution = "매도 위축"
    case neutral = "눈치보기 혼조"
    case bullishConviction = "강한 매수확신"
    case extremeFOMO = "극단적 과열"
    
    /// 점수(0~100)에 해당하는 심리 국면을 판별하는 정적 메서드
    static func from(score: Int) -> MarketSentimentRegime {
        switch score {
        case ..<22:
            return .panicSell
        case 22..<40:
            return .bearishCaution
        case 40..<62:
            return .neutral
        case 62..<82:
            return .bullishConviction
        default:
            return .extremeFOMO
        }
    }
}

/// 종목별 실시간 시장참여자 매매심리 추정 결과 모델
nonisolated struct MarketParticipantSentiment: Sendable {
    let score: Int
    let regime: MarketSentimentRegime
    let aggressionScore: Double
    let convictionScore: Double
    let resilienceScore: Double
    let urgencyScore: Double
    
    static let neutralDefault = MarketParticipantSentiment(
        score: 50,
        regime: .neutral,
        aggressionScore: 0.5,
        convictionScore: 0.5,
        resilienceScore: 0.5,
        urgencyScore: 0.5
    )
    
    /// 호가잔량비, 체결강도, 가격방어율, 허수취소율, 틱가속도를 결합해 0~100점 매매심리 지수를 산출하는 메서드
    static func evaluate(
        bidAskRatio: Double,
        buyPressure: Double,
        defenseRatio: Double,
        cancellationRate: Double,
        tickVelocityRatio: Double
    ) -> MarketParticipantSentiment {
        // 1. 공격성 (Aggression, 35%): 시장가 매수 체결 비중(0.0 ~ 1.0)
        let aggression = min(1.0, max(0.0, buyPressure))
        
        // 2. 신뢰도 (Conviction, 30%): 호가잔량비 우위에서 허수 취소 비율을 차감한 실질 매수 지지력
        let normalizedRatio = min(1.0, max(0.0, bidAskRatio / 3.0))
        let authenticity = min(1.0, max(0.0, 1.0 - cancellationRate))
        let conviction = normalizedRatio * authenticity
        
        // 3. 탄력성 (Resilience, 20%): 장중 눌림목 하방 충격 흡수율
        let resilience = min(1.0, max(0.0, defenseRatio))
        
        // 4. 긴급성 (Urgency, 15%): 평소 대비 최근 체결 속도 가속도(방향성은 공격성과 결합)
        let clampedVelocity = min(2.0, max(0.0, tickVelocityRatio)) / 2.0
        let directionalUrgency = buyPressure >= 0.5
            ? (0.5 + clampedVelocity * 0.5)
            : (0.5 - clampedVelocity * 0.5)
        
        let weighted = (aggression * 0.35)
            + (conviction * 0.30)
            + (resilience * 0.20)
            + (directionalUrgency * 0.15)
        
        let finalScore = min(100, max(0, Int((weighted * 100.0).rounded())))
        return MarketParticipantSentiment(
            score: finalScore,
            regime: MarketSentimentRegime.from(score: finalScore),
            aggressionScore: aggression,
            convictionScore: conviction,
            resilienceScore: resilience,
            urgencyScore: directionalUrgency
        )
    }
}
