// [TradingLogEntry.swift - 블럭 1/1]
// ============================================================================
// 파일명: TradingLogEntry.swift
// 설명: 자동매매 시스템의 시그널 발생, 주문 실행, 오류 내역을 실제 이벤트 발생일시(timestamp)와 함께 기록하는 로그 모델 모듈
// 변경이력:
// 1. 2026-12-25 13:30, 자동매매 시스템 시그널·주문·오류 로그 모델 초기 정의
// 2. 2026-12-30 07:47, SwiftData 영속 저장소 복원 로그 여부 판별용 isRestoredAuditLog 계산 프로퍼티 추가
// 3. 2026-12-31 11:50, 복원 로그와 실시간 로그 모두 맨 좌측에 실제 이벤트 발생일시(timestamp)를 표시하도록 생성자 확장
// 4. 2027-01-02 12:42, Copilot, 시그널·매매 이벤트 유형과 진단 심각도 분리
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
    let diagnosticLevel: DiagnosticLogLevel
    let symbol: String?
    let message: String
    let isRestoredAuditLog: Bool
    
    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: Level,
        diagnosticLevel: DiagnosticLogLevel? = nil,
        symbol: String? = nil,
        message: String,
        isRestoredAuditLog: Bool = false
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        switch level {
        case .info, .signal, .trade: self.diagnosticLevel = diagnosticLevel ?? .info
        case .warning: self.diagnosticLevel = diagnosticLevel ?? .warning
        case .error: self.diagnosticLevel = diagnosticLevel ?? .error
        }
        self.symbol = symbol
        self.message = message
        self.isRestoredAuditLog = isRestoredAuditLog || (message.hasPrefix("[") && message.contains("복원]"))
    }
}
