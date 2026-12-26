// ============================================================================
// 파일명: KRXMarketHolidayCalendar.swift
// 생성일시: 2026-12-25 20:08:00
// 설명: 한국거래소(KRX) 주말 및 주요 법정 공휴일 휴장 여부를 판별하는 도메인 유틸리티 모듈
// ============================================================================

import Foundation

/// 한국거래소(KRX) 휴장일 판별 유틸리티 열거형
nonisolated enum KRXMarketHolidayCalendar {
    private static let seoulTimeZone = TimeZone(identifier: "Asia/Seoul")!
    
    /// 양력 고정 공휴일 및 2026년 주요 음력·대체 공휴일 목록 (MM-dd 또는 yyyy-MM-dd)
    private static let fixedMonthDayHolidays: [String: String] = [
        "01-01": "신정",
        "03-01": "삼일절",
        "05-01": "근로자의 날",
        "05-05": "어린이날",
        "06-06": "현충일",
        "08-15": "광복절",
        "10-03": "개천절",
        "10-09": "한글날",
        "12-25": "성탄절",
        "12-31": "연말 휴장일"
    ]
    
    private static let specificYearHolidays: [String: String] = [
        "2026-02-16": "설날 연휴",
        "2026-02-17": "설날",
        "2026-02-18": "설날 연휴",
        "2026-03-02": "삼일절 대체공휴일",
        "2026-05-24": "부처님오신날",
        "2026-05-25": "부처님오신날 대체공휴일",
        "2026-08-17": "광복절 대체공휴일",
        "2026-09-24": "추석 연휴",
        "2026-09-25": "추석",
        "2026-09-26": "추석 연휴",
        "2026-10-05": "개천절 대체공휴일"
    ]
    
    /// 주어진 시각(KST 기준)이 휴장일이면 사유 문자열을 반환하고, 개장일이면 nil을 반환하는 메서드
    static func holidayDescription(for date: Date) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = seoulTimeZone
        
        let weekday = calendar.component(.weekday, from: date)
        if weekday == 1 { return "일요일 주말 휴장" }
        if weekday == 7 { return "토요일 주말 휴장" }
        
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        
        let fullKey = String(format: "%04d-%02d-%02d", year, month, day)
        if let specificReason = specificYearHolidays[fullKey] {
            return specificReason
        }
        
        let monthDayKey = String(format: "%02d-%02d", month, day)
        if let fixedReason = fixedMonthDayHolidays[monthDayKey] {
            return fixedReason
        }
        
        return nil
    }
}
