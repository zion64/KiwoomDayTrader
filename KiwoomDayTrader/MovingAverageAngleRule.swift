// ============================================================================
// 파일명: MovingAverageAngleRule.swift
// 생성일시: 2026-12-26 11:22:00
// 설명: 이동평균선(3·5·20이평)의 기준 분봉(1·3·5분봉) 및 각도(°) 조건 활성화 여부와 최소 임계 각도를 캡슐화하는 규칙 모델 모듈
// ============================================================================

import Foundation

/// 이동평균선 각도 계산 기준 분봉 및 필터 조건 규칙 구조체
nonisolated struct MovingAverageAngleRule: Sendable, Equatable {
    let timeframe: CandleTimeframeOption
    let useMA3: Bool
    let minAngleMA3: Double
    let useMA5: Bool
    let minAngleMA5: Double
    let useMA20: Bool
    let minAngleMA20: Double
    
    init(
        timeframe: CandleTimeframeOption = .min1,
        useMA3: Bool,
        minAngleMA3: Double,
        useMA5: Bool,
        minAngleMA5: Double,
        useMA20: Bool,
        minAngleMA20: Double
    ) {
        self.timeframe = timeframe
        self.useMA3 = useMA3
        self.minAngleMA3 = minAngleMA3
        self.useMA5 = useMA5
        self.minAngleMA5 = minAngleMA5
        self.useMA20 = useMA20
        self.minAngleMA20 = minAngleMA20
    }
    
    /// 활성화된 이평선 조건이 하나라도 있는지 반환하는 계산 프로퍼티
    var hasAnyActiveCondition: Bool {
        return useMA3 || useMA5 || useMA20
    }
    
    /// 활성화된 조건들을 사람이 읽기 쉬운 로그 요약 문자열로 반환하는 메서드
    func describeMatchedConditions(angles: (ma3: Double, ma5: Double, ma20: Double)) -> String {
        var parts: [String] = []
        if useMA3 {
            parts.append(String(format: "MA3 %.1f°(≥%.0f°)", angles.ma3, minAngleMA3))
        }
        if useMA5 {
            parts.append(String(format: "MA5 %.1f°(≥%.0f°)", angles.ma5, minAngleMA5))
        }
        if useMA20 {
            parts.append(String(format: "MA20 %.1f°(≥%.0f°)", angles.ma20, minAngleMA20))
        }
        if parts.isEmpty {
            return "\(timeframe.rawValue) 이평조건 미사용"
        }
        return "[\(timeframe.rawValue)] " + parts.joined(separator: ", ")
    }
}
