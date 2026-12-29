// [TradingLogEntry.swift - 블럭 1/1]
// ============================================================================
// 파일명: TradingLogEntry.swift
// 설명: 자동매매 시스템의 시그널 발생, 주문 실행, 오류 내역을 UI 및 파일에 기록하기 위한 로그 모델 모듈
// 변경이력:
// 1. 2026-12-25 13:30, 자동매매 시스템 시그널·주문·오류 로그 모델 초기 정의
// 2. 2026-12-30 07:47, SwiftData 영속 저장소 복원 로그 여부 판별용 isRestoredAuditLog 계산 프로퍼티 추가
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
    
    /// SwiftData 영속 저장소에서 부팅 시 복원된 과거 감사 로그인지 여부를 반환하는 계산 프로퍼티
    var isRestoredAuditLog: Bool {
        return message.hasPrefix("[") && message.contains(" 복원]")
    }
    
    init(level: Level, symbol: String? = nil, message: String) {
        self.id = UUID()
        self.timestamp = Date()
        self.level = level
        self.symbol = symbol
        self.message = message
    }
}
