// ============================================================================
// 파일명: DiagnosticLogLevel.swift
// 설명: 일반 진단 로그의 심각도와 최소 출력 수준을 정의합니다.
// 변경이력:
// 1. 2027-01-02 12:42, Copilot, 공통 로그 수준과 구버전 설정 기본값을 위한 타입 추가
// ============================================================================

import Foundation

nonisolated enum DiagnosticLogLevel: String, Codable, CaseIterable, Identifiable, Sendable {
    case trace = "TRACE"
    case debug = "DEBUG"
    case info = "INFO"
    case warning = "WARN"
    case error = "ERROR"
    case critical = "CRITICAL"

    var id: String { rawValue }

    private var priority: Int {
        switch self {
        case .trace: return 0
        case .debug: return 1
        case .info: return 2
        case .warning: return 3
        case .error: return 4
        case .critical: return 5
        }
    }

    func includes(_ level: DiagnosticLogLevel) -> Bool {
        level.priority >= priority
    }
}
