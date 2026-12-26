// ============================================================================
// 파일명: CurrencyFormatter.swift
// 생성일시: 2026-12-26 12:43:00
// 설명: 앱 전역에서 화폐(원화) 및 수량 숫자를 일관된 천 단위 콤마 형식으로 변환하는 공용 포맷터 유틸리티 모듈
// ============================================================================

import Foundation

/// 천 단위 콤마 화폐 및 숫자 포맷터 유틸리티 열거형
nonisolated enum CurrencyFormatter {
    private static let decimalFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = ","
        formatter.usesGroupingSeparator = true
        return formatter
    }()
    
    /// 정수를 천 단위 콤마 문자열로 변환하는 메서드 (예: 1000000 -> "1,000,000")
    static func formatDecimal(_ value: Int) -> String {
        return decimalFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
    
    /// 숫자 문자열에서 숫자만 추출해 천 단위 콤마 문자열로 재정렬하는 메서드 (예: "1000000" -> "1,000,000")
    static func formatNumericString(_ rawText: String) -> String {
        let digits = rawText.filter { $0.isNumber }
        guard !digits.isEmpty, let number = Int(digits) else {
            return digits
        }
        return formatDecimal(number)
    }
    
    /// 원화 화폐 단위 문자열로 변환하는 메서드 (예: 1000000 -> "1,000,000원")
    static func formatKRW(_ amount: Int) -> String {
        return "\(formatDecimal(amount))원"
    }
    
    /// 부호(+/-)가 포함된 원화 화폐 단위 문자열로 변환하는 메서드 (예: 15000 -> "+15,000원", -8000 -> "-8,000원")
    static func formatSignedKRW(_ amount: Int) -> String {
        if amount > 0 {
            return "+\(formatDecimal(amount))원"
        } else if amount < 0 {
            return "-\(formatDecimal(abs(amount)))원"
        } else {
            return "0원"
        }
    }
}
