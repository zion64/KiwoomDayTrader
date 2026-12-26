// ============================================================================
// 파일명: TimeframeAngleRule.swift
// 생성일시: 2026-12-25 17:17:00
// 설명: 1분·3분·5분·20분봉 각각의 추세 필터 활성화 여부와 개별 최소 우상향 각도(°) 기준을 캡슐화하는 도메인 모델 모듈
// ============================================================================

import Foundation

/// 다중 타임프레임(1분·3분·5분·20분봉) 개별 추세 각도 조건 모델
nonisolated struct TimeframeAngleRule: Sendable, Equatable {
    var use1Min: Bool
    var minAngle1Min: Double
    
    var use3Min: Bool
    var minAngle3Min: Double
    
    var use5Min: Bool
    var minAngle5Min: Double
    
    var use20Min: Bool
    var minAngle20Min: Double
    
    init(
        use1Min: Bool = true,
        minAngle1Min: Double = 10.0,
        use3Min: Bool = true,
        minAngle3Min: Double = 10.0,
        use5Min: Bool = true,
        minAngle5Min: Double = 10.0,
        use20Min: Bool = false,
        minAngle20Min: Double = 5.0
    ) {
        self.use1Min = use1Min
        self.minAngle1Min = minAngle1Min
        self.use3Min = use3Min
        self.minAngle3Min = minAngle3Min
        self.use5Min = use5Min
        self.minAngle5Min = minAngle5Min
        self.use20Min = use20Min
        self.minAngle20Min = minAngle20Min
    }
    
    /// 현재 1·3·5·20분봉 각도 측정치가 활성화된 모든 분봉 조건을 충족하는지 검증하는 메서드
    func isSatisfied(by angles: (angle1Min: Double, angle3Min: Double, angle5Min: Double, angle20Min: Double)) -> Bool {
        if use1Min && angles.angle1Min < minAngle1Min { return false }
        if use3Min && angles.angle3Min < minAngle3Min { return false }
        if use5Min && angles.angle5Min < minAngle5Min { return false }
        if use20Min && angles.angle20Min < minAngle20Min { return false }
        return true
    }
    
    /// 활성화된 분봉들의 각도 요약 문자열(예: "1m:14°/3m:11°/20m:7°")을 생성하는 메서드
    func formattedSummary(from angles: (angle1Min: Double, angle3Min: Double, angle5Min: Double, angle20Min: Double)) -> String {
        var parts: [String] = []
        if use1Min { parts.append(String(format: "1m:%.0f°", angles.angle1Min)) }
        if use3Min { parts.append(String(format: "3m:%.0f°", angles.angle3Min)) }
        if use5Min { parts.append(String(format: "5m:%.0f°", angles.angle5Min)) }
        if use20Min { parts.append(String(format: "20m:%.0f°", angles.angle20Min)) }
        return parts.isEmpty ? "분봉필터미사용" : parts.joined(separator: "/")
    }
}
