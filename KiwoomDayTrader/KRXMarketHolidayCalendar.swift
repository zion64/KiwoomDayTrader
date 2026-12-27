// ============================================================================
// 파일명: KRXMarketHolidayCalendar.swift
// 설명: SwiftData 저장소(KRXHolidayStore)의 스레드 안전 스냅샷을 조회하여 KRX 휴장일 및 단축·지연 개장 시각을 판별하는 모듈
// 변경이력:
// 1. 2026-12-25 20:08, 한국거래소(KRX) 주말 및 공휴일 휴장 판별 유틸리티 초기 구현
// 2. 2026-12-27 11:36, 하드코딩 제거 및 외부 JSON 동적 로드 구조로 전환
// 3. 2026-12-27 12:05, SwiftData 저장소(KRXHolidayStore) 기반 스레드 안전 휴장일 조회 구조로 전환
// 4. 2026-12-27 13:30, 수능일·연초 개장일 등 단축·지연 개장 시각을 조회하는 customTradingSchedule(for:) 메서드 추가
// ============================================================================

import Foundation

/// 한국거래소(KRX) 주말·공휴일 휴장 및 단축·지연 개장일 운영 시각 판별 유틸리티 열거형
nonisolated enum KRXMarketHolidayCalendar {
    private static let seoulTimeZone = TimeZone(identifier: "Asia/Seoul")!
    
    /// 주어진 시각(KST 기준)이 휴장일이면 사유 문자열을 반환하고, 개장일(단축·지연 개장일 포함)이면 nil을 반환하는 메서드
    static func holidayDescription(for date: Date) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = seoulTimeZone
        
        let weekday = calendar.component(.weekday, from: date)
        if weekday == 1 { return "일요일 주말 휴장" }
        if weekday == 7 { return "토요일 주말 휴장" }
        
        let snapshot = KRXHolidayStore.currentLookupSnapshot()
        
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        
        let fullKey = String(format: "%04d-%02d-%02d", year, month, day)
        if snapshot.specificSpecialScheduleMap[fullKey] != nil {
            return nil
        }
        if let specificReason = snapshot.specificDateMap[fullKey], !specificReason.isEmpty {
            return specificReason
        }
        
        let monthDayKey = String(format: "%02d-%02d", month, day)
        if snapshot.annualSpecialScheduleMap[monthDayKey] != nil {
            return nil
        }
        if let fixedReason = snapshot.annualFixedMap[monthDayKey], !fixedReason.isEmpty {
            return fixedReason
        }
        
        return nil
    }
    
    /// 주어진 날짜(KST 기준)에 단축·지연 개장 시각(수능일 10:00~16:30, 연초 개장일 등)이 설정되어 있으면 반환하는 메서드
    static func customTradingSchedule(for date: Date) -> KRXSpecialTradingSchedule? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = seoulTimeZone
        
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        
        let snapshot = KRXHolidayStore.currentLookupSnapshot()
        let fullKey = String(format: "%04d-%02d-%02d", year, month, day)
        if let specificSchedule = snapshot.specificSpecialScheduleMap[fullKey] {
            return specificSchedule
        }
        
        let monthDayKey = String(format: "%02d-%02d", month, day)
        if let annualSchedule = snapshot.annualSpecialScheduleMap[monthDayKey] {
            return annualSchedule
        }
        
        return nil
    }
}
