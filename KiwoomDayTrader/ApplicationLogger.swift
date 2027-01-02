// ============================================================================
// 파일명: ApplicationLogger.swift
// 설명: 진단 로그의 카테고리, 민감정보 마스킹 및 시스템 로그 출력을 담당합니다.
// 변경이력:
// 1. 2027-01-02 12:42, Copilot, 공통 진단 로그와 출력 대상별 마스킹 추가
// ============================================================================

import Foundation
import os

nonisolated enum ApplicationLogCategory: String, Sendable {
    case application
    case rest
    case webSocket
    case trading
    case persistence
    case audit
}

nonisolated enum LogRedactor {
    private static let sensitiveKey = #"authorization|access[_-]?token|refresh[_-]?token|token|app[_-]?key|app[_-]?secret|api[_-]?key|api[_-]?secret|service[_-]?key|secret[_-]?key|password|account[_-]?(?:number|no)|acct[_-]?no|acnt[_-]?no|orig[_-]?ord[_-]?no|ord[_-]?no|order[_-]?(?:number|no)|계좌\s*번호|주문\s*번호|원주문(?:번호)?"#
    private static let patterns: [(NSRegularExpression, String)] = [
        (
            try! NSRegularExpression(
                pattern: #"(?i)(["']?authorization["']?\s*[:=]\s*)(?:basic|bearer)\s+[^,\s&|]+"#
            ),
            "$1[REDACTED]"
        ),
        (
            try! NSRegularExpression(
                pattern: #"(?i)(["']?(?:\#(sensitiveKey))["']?\s*[:=]\s*)"[^"\\]*(?:\\.[^"\\]*)*""#
            ),
            "$1\"[REDACTED]\""
        ),
        (
            try! NSRegularExpression(
                pattern: #"(?i)(["']?(?:\#(sensitiveKey))["']?\s*[:=]\s*)'[^'\\]*(?:\\.[^'\\]*)*'"#
            ),
            "$1'[REDACTED]'"
        ),
        (
            try! NSRegularExpression(
                pattern: #"(?i)(["']?(?:\#(sensitiveKey))["']?\s*[:=]\s*)(?!\[REDACTED\])(?:bearer\s+)?[^,\s"'&|)\]}]+"#
            ),
            "$1[REDACTED]"
        ),
        (
            try! NSRegularExpression(pattern: #"(?i)\bbearer\s+[a-z0-9._~+/\-=]+"#),
            "Bearer [REDACTED]"
        ),
        (
            try! NSRegularExpression(pattern: #"(?i)(https?://)[^/\s@]+@"#),
            "$1[REDACTED]@"
        )
    ]
    private static let numbers = try! NSRegularExpression(pattern: #"[-+]?\d[\d,.]*"#)

    static func redact(_ message: String) -> String {
        patterns.reduce(message) { value, item in
            item.0.stringByReplacingMatches(
                in: value,
                range: NSRange(value.startIndex..., in: value),
                withTemplate: item.1
            )
        }
    }

    static func systemMessage(_ message: String) -> String {
        let safe = redact(message)
        return numbers.stringByReplacingMatches(
            in: safe,
            range: NSRange(safe.startIndex..., in: safe),
            withTemplate: "[숫자]"
        )
    }
}

nonisolated protocol DiagnosticLogSink: Sendable {
    func write(level: DiagnosticLogLevel, category: ApplicationLogCategory, message: String)
}

nonisolated struct OSLogSink: DiagnosticLogSink {
    func write(level: DiagnosticLogLevel, category: ApplicationLogCategory, message: String) {
        let logger = Logger(subsystem: "KiwoomDayTrader", category: category.rawValue)
        let safeMessage = LogRedactor.systemMessage(message)
        switch level {
        case .trace, .debug:
            logger.debug("\(safeMessage, privacy: .public)")
        case .info:
            logger.info("\(safeMessage, privacy: .public)")
        case .warning:
            logger.warning("\(safeMessage, privacy: .public)")
        case .error:
            logger.error("\(safeMessage, privacy: .public)")
        case .critical:
            logger.fault("\(safeMessage, privacy: .public)")
        }
    }
}
