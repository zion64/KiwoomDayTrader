// ============================================================================
// 파일명: CandleTimeframeOption.swift
// 생성일시: 2026-12-25 18:02:00
// 설명: 실시간 캔들 차트 뷰어에서 사용자가 선택 전환할 수 있는 분봉 타임프레임(1분·3분·5분·20분봉) 열거형 모델 모듈
// ============================================================================

import Foundation

/// 실시간 캔들 차트 타임프레임 선택 옵션 열거형
nonisolated enum CandleTimeframeOption: String, CaseIterable, Identifiable, Sendable {
    case min1 = "1분봉"
    case min3 = "3분봉"
    case min5 = "5분봉"
    case min20 = "20분봉"
    
    var id: String { rawValue }
}
