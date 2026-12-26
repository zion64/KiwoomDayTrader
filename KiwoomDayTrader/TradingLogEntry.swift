// ============================================================================
// 파일명: TradingLogEntry.swift
// 생성일시: 2026-12-25 13:30:00
// 설명: 자동매매 시스템의 시그널 발생, 주문 실행, 오류 내역을 UI 및 파일에 기록하기 위한 로그 모델 모듈
// ============================================================================

import Foundation

/// 시스템 및 매매 이벤트 로그 모델
struct TradingLogEntry: Identifiable, Sendable {
    enum Level: String, Sendable {
        case info = "INFO"
        case signal = "SIGNAL"
        case trade = "TRADE"
        case warning = "WARN"
        case error = "ERROR"
    }
    
    let id: UUID
    let timestamp: Date
    let level: Level
    let symbol: String?
    let message: String
    
    init(level: Level, symbol: String? = nil, message: String) {
        self.id = UUID()
        self.timestamp = Date()
        self.level = level
        self.symbol = symbol
        self.message = message
    }
}

