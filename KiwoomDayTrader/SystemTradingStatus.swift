// ============================================================================
// 파일명: SystemTradingStatus.swift
// 생성일시: 2026-12-25 14:46:00
// 설명: 한국거래소(KRX) 정규장 시간대, 공휴일 휴장 상태 및 긴급 정지 상태를 명확히 구분하여 정의하는 열거형 모듈
// ============================================================================

import Foundation

/// 시장 운영 시간대 및 긴급 정지 상태 정의 열거형
nonisolated enum SystemTradingStatus: String, Sendable {
    case idle = "확인 전"
    case preMarket = "장 시작 준비 (08:30~09:00)"
    case activeTrading = "정규장 시간 (09:00~15:15)"
    case liquidating = "장 마감 청산 구간 (15:15~15:20)"
    case closed = "장 마감"
    case closedHoliday = "휴장일 (공휴일)"
    case emergencyStopped = "긴급 정지(Kill Switch)"
}

