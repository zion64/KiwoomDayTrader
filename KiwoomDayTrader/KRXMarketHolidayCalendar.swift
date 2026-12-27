// ============================================================================
// 파일명: KRXMarketHolidayCalendar.swift
// 설명: 하드코딩된 휴장일 목록을 제거하고 외부 JSON 파일(krx_holidays.json)에서 휴장일 데이터를 로드하여 판별하는 모듈
// 변경이력:
// 1. 2026-12-25 20:08, 한국거래소(KRX) 주말 및 공휴일 휴장 판별 유틸리티 초기 구현
// 2. 2026-12-27 11:36, 코드 내 하드코딩된 공휴일 딕셔너리를 제거하고 외부 JSON 파일(krx_holidays.json) 동적 로드 구조로 전환
// ============================================================================

import Foundation

/// 외부 JSON 파일(krx_holidays.json) 디코딩 스키마 모델
nonisolated struct KRXHolidayScheduleDocument: Codable, Sendable {
    /// 매년 반복되는 양력 고정 휴장일 (키 형식: "MM-dd", 값: 휴장 사유)
    let fixedMonthDayHolidays: [String: String]
    /// 연도별 음력·대체·임시 공휴일 (키 형식: "yyyy-MM-dd", 값: 휴장 사유)
    let specificYearHolidays: [String: String]
    
    static let empty = KRXHolidayScheduleDocument(
        fixedMonthDayHolidays: [:],
        specificYearHolidays: [:]
    )
}

/// 한국거래소(KRX) 주말 및 외부 JSON 휴장일 판별 유틸리티 열거형
nonisolated enum KRXMarketHolidayCalendar {
    private static let seoulTimeZone = TimeZone(identifier: "Asia/Seoul")!
    private static let cacheLock = NSLock()
    private static var cachedDocument: KRXHolidayScheduleDocument?
    private static var cachedFileModDate: Date?
    
    /// 외부 휴장일 JSON 파일 경로(~/Library/Application Support/KiwoomDayTrader/krx_holidays.json)를 반환하는 메서드
    static func externalHolidayFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dirURL = appSupport.appendingPathComponent("KiwoomDayTrader", isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        return dirURL.appendingPathComponent("krx_holidays.json")
    }
    
    /// 주어진 시각(KST 기준)이 휴장일이면 사유 문자열을 반환하고, 개장일이면 nil을 반환하는 메서드
    static func holidayDescription(for date: Date) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = seoulTimeZone
        
        let weekday = calendar.component(.weekday, from: date)
        if weekday == 1 { return "일요일 주말 휴장" }
        if weekday == 7 { return "토요일 주말 휴장" }
        
        let schedule = loadHolidaySchedule()
        
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        
        let fullKey = String(format: "%04d-%02d-%02d", year, month, day)
        if let specificReason = schedule.specificYearHolidays[fullKey], !specificReason.isEmpty {
            return specificReason
        }
        
        let monthDayKey = String(format: "%02d-%02d", month, day)
        if let fixedReason = schedule.fixedMonthDayHolidays[monthDayKey], !fixedReason.isEmpty {
            return fixedReason
        }
        
        return nil
    }
    
    /// 외부 JSON 파일 또는 앱 번들 JSON에서 휴장일 데이터를 읽어 메모리 캐시와 동기화하는 내부 메서드
    private static func loadHolidaySchedule() -> KRXHolidayScheduleDocument {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        
        let externalURL = externalHolidayFileURL()
        let fileManager = FileManager.default
        
        // 1. Application Support 외부 JSON 파일이 없으면 초기 빈 JSON 스키마 파일 생성 (번들 리소스가 있으면 복사)
        if !fileManager.fileExists(atPath: externalURL.path) {
            if let bundleURL = Bundle.main.url(forResource: "krx_holidays", withExtension: "json"),
               let bundleData = try? Data(contentsOf: bundleURL) {
                try? bundleData.write(to: externalURL, options: .atomic)
            } else {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                if let templateData = try? encoder.encode(KRXHolidayScheduleDocument.empty) {
                    try? templateData.write(to: externalURL, options: .atomic)
                }
            }
        }
        
        // 2. 파일 수정 시각이 이전과 동일하면 메모리 캐시 즉시 반환
        let attrs = try? fileManager.attributesOfItem(atPath: externalURL.path)
        let modDate = attrs?[.modificationDate] as? Date
        if let cached = cachedDocument, let currentMod = modDate, cachedFileModDate == currentMod {
            return cached
        }
        
        // 3. 외부 JSON 파일 파싱 및 캐시 갱신
        guard let data = try? Data(contentsOf: externalURL),
              let decoded = try? JSONDecoder().decode(KRXHolidayScheduleDocument.self, from: data) else {
            return cachedDocument ?? .empty
        }
        
        cachedDocument = decoded
        cachedFileModDate = modDate
        return decoded
    }
}
