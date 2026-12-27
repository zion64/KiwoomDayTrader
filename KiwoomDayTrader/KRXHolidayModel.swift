// ============================================================================
// 파일명: KRXHolidayModel.swift
// 설명: SwiftData(@Model) 기반 KRX 휴장일 및 단축·지연 개장일(수능일 10:00~16:30 등) 운영 시각 관리 저장소 모듈
// 변경이력:
// 1. 2026-12-27 12:05, SwiftData(@Model) 기반 KRX 휴장일 엔티티 및 스레드 안전 조회 저장소 초기 구현
// 2. 2026-12-27 12:25, 데이터 출처(source: "USER" | "KASI_API") 구분 추가, 사용자 직접 등록 데이터 오버라이트 방지 및 하루 1회 자동 동기화 구현
// 3. 2026-12-27 12:38, 공공데이터포털 XML·JSON 듀얼 파서 및 상세 에러 코드 추출 추가
// 4. 2026-12-27 12:41, 엔드포인트 URL 자동 보정 제거(사용자 입력 URL 그대로 호출) 및 HTTP·공공데이터포털 구체적 에러 사유 표시 유지
// 5. 2026-12-27 12:52, Keychain 저장 인증키 연동 및 일 1회 동기화 기록 검증 강화
// 6. 2026-12-27 13:10, 사용자 지정 조회 연도(solYear: kasiHolidayTargetYear) 요청변수 연동 및 해당 연도 단위 안전 갱신 적용
// 7. 2026-12-27 13:15, 매년 반복("MM-dd")으로 등록된 사용자 보호 휴장일과 겹치는 연도별 API 휴장일("yyyy-MM-dd") 중복 추가 방지 및 자동 정리
// 8. 2026-12-27 13:30, 단축·지연 개장일(isSpecialTradingDay: true, 개장·청산·마감 시/분) 스키마 및 스레드 안전 조회 스냅샷 확장
// 9. 2026-12-27 14:02, Swift 6 strict concurrency 준수를 위해 스냅샷 락과 캐시 변수를 nonisolated 파일 스코프로 분리
// ============================================================================

import Foundation
import SwiftData
import Combine

/// 데이터 출처 구분 상수 ("USER": 사용자 직접 등록/수정, "KASI_API": 한국천문연구원 특일 정보 OpenAPI 동기화)
nonisolated enum KRXHolidaySourceType {
    static let user = "USER"
    static let kasiApi = "KASI_API"
}

/// 특정 날짜에 적용되는 단축·지연 개장(수능일·연초 개장일 등) 운영 시각 스냅샷
nonisolated struct KRXSpecialTradingSchedule: Sendable, Equatable {
    let reason: String
    let openHour: Int
    let openMinute: Int
    let liquidateHour: Int
    let liquidateMinute: Int
    let closeHour: Int
    let closeMinute: Int
    
    var formattedTimeRange: String {
        String(format: "%02d:%02d~%02d:%02d", openHour, openMinute, closeHour, closeMinute)
    }
}

/// SwiftData 영구 저장소에 저장되는 KRX 휴장일 및 단축·지연 개장일 데이터 모델
@Model
final class KRXHolidayRecord {
    /// 고유 키 ("MM-dd" 형식: 매년 반복, "yyyy-MM-dd" 형식: 특정 연도)
    @Attribute(.unique) var dateKey: String
    /// 사유 (예: "설날 연휴", "근로자의 날", "대학수학능력시험일", "연초 개장일")
    var reason: String
    /// true이면 매년 반복되는 양력 고정 일정(MM-dd), false이면 특정 연도 지정 일정(yyyy-MM-dd)
    var isAnnualRecurring: Bool
    /// 데이터 출처 ("USER" 또는 "KASI_API") — KASI_API 갱신 시 "USER" 레코드는 절대 오버라이트하지 않음
    var source: String = "USER"
    /// true이면 종일 휴장이 아니라 개장·청산·마감 시각만 변경되는 단축·지연 개장일
    var isSpecialTradingDay: Bool = false
    /// 단축·지연 개장 시각 (시/분, 기본 10:00)
    var customOpenHour: Int = 10
    var customOpenMinute: Int = 0
    /// 단축·지연 일괄 청산 시각 (시/분, 기본 16:15)
    var customLiquidateHour: Int = 16
    var customLiquidateMinute: Int = 15
    /// 단축·지연 장 종료 시각 (시/분, 기본 16:30)
    var customCloseHour: Int = 16
    var customCloseMinute: Int = 30
    /// 등록 또는 최종 수정 시각
    var updatedAt: Date
    
    init(
        dateKey: String,
        reason: String,
        isAnnualRecurring: Bool,
        source: String = KRXHolidaySourceType.user,
        isSpecialTradingDay: Bool = false,
        customOpenHour: Int = 10,
        customOpenMinute: Int = 0,
        customLiquidateHour: Int = 16,
        customLiquidateMinute: Int = 15,
        customCloseHour: Int = 16,
        customCloseMinute: Int = 30,
        updatedAt: Date = Date()
    ) {
        self.dateKey = dateKey
        self.reason = reason
        self.isAnnualRecurring = isAnnualRecurring
        self.source = source
        self.isSpecialTradingDay = isSpecialTradingDay
        self.customOpenHour = customOpenHour
        self.customOpenMinute = customOpenMinute
        self.customLiquidateHour = customLiquidateHour
        self.customLiquidateMinute = customLiquidateMinute
        self.customCloseHour = customCloseHour
        self.customCloseMinute = customCloseMinute
        self.updatedAt = updatedAt
    }
}
/// 어느 스레드(MarketScheduler / MainActor)에서든 즉시 조회 가능한 불변 스냅샷
nonisolated struct KRXHolidayLookupSnapshot: Sendable {
    let annualFixedMap: [String: String]
    let specificDateMap: [String: String]
    let annualSpecialScheduleMap: [String: KRXSpecialTradingSchedule]
    let specificSpecialScheduleMap: [String: KRXSpecialTradingSchedule]
    
    static let empty = KRXHolidayLookupSnapshot(
        annualFixedMap: [:],
        specificDateMap: [:],
        annualSpecialScheduleMap: [:],
        specificSpecialScheduleMap: [:]
    )
}

private nonisolated let holidaySnapshotLock = NSLock()
private nonisolated(unsafe) var holidayCachedSnapshot: KRXHolidayLookupSnapshot = .empty

/// SwiftData ModelContainer 관리, 사용자 데이터 보호 및 천문연구원 OpenAPI 일 1회 동기화 전담 저장소 클래스
@MainActor
final class KRXHolidayStore: ObservableObject {
    static let shared = KRXHolidayStore()
    
    @Published private(set) var records: [KRXHolidayRecord] = []
    @Published private(set) var isSyncingApi: Bool = false
    @Published private(set) var lastApiSyncStatus: String?
    
    let modelContainer: ModelContainer
    private let seoulTimeZone = TimeZone(identifier: "Asia/Seoul")!
    private let lastSyncDateDefaultsKey = "com.kiwoomdaytrader.kasi.holiday.lastSyncDateKST"
    
    private init() {
        let schema = Schema([KRXHolidayRecord.self])
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? FileManager.default.temporaryDirectory
        let dirURL = appSupport.appendingPathComponent("KiwoomDayTrader", isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        let storeURL = dirURL.appendingPathComponent("KRXHolidaysV2.store")
        
        let config = ModelConfiguration("KRXHolidaysV2", schema: schema, url: storeURL)
        do {
            self.modelContainer = try ModelContainer(for: schema, configurations: [config])
        } catch {
            let fallbackConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            self.modelContainer = try! ModelContainer(for: schema, configurations: [fallbackConfig])
        }
        
        reloadAll()
    }
    
    /// 백그라운드 스레드에서도 락 기반으로 안전하게 휴장일·단축개장 스냅샷을 조회하는 정적 메서드
    nonisolated static func currentLookupSnapshot() -> KRXHolidayLookupSnapshot {
        holidaySnapshotLock.lock()
        defer { holidaySnapshotLock.unlock() }
        return holidayCachedSnapshot
    }
    
    /// SwiftData 저장소에서 전체 일정을 불러와 UI 상태와 스레드 안전 캐시를 동기화하는 메서드
    func reloadAll() {
        let context = modelContainer.mainContext
        let descriptor = FetchDescriptor<KRXHolidayRecord>(
            sortBy: [SortDescriptor(\.dateKey, order: .forward)]
        )
        let fetched = (try? context.fetch(descriptor)) ?? []
        self.records = fetched
        
        var annualHolidays: [String: String] = [:]
        var specificHolidays: [String: String] = [:]
        var annualSpecials: [String: KRXSpecialTradingSchedule] = [:]
        var specificSpecials: [String: KRXSpecialTradingSchedule] = [:]
        
        for item in fetched where !item.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if item.isSpecialTradingDay {
                let schedule = KRXSpecialTradingSchedule(
                    reason: item.reason,
                    openHour: item.customOpenHour,
                    openMinute: item.customOpenMinute,
                    liquidateHour: item.customLiquidateHour,
                    liquidateMinute: item.customLiquidateMinute,
                    closeHour: item.customCloseHour,
                    closeMinute: item.customCloseMinute
                )
                if item.isAnnualRecurring {
                    annualSpecials[item.dateKey] = schedule
                } else {
                    specificSpecials[item.dateKey] = schedule
                }
            } else {
                if item.isAnnualRecurring {
                    annualHolidays[item.dateKey] = item.reason
                } else {
                    specificHolidays[item.dateKey] = item.reason
                }
            }
        }
        
        holidaySnapshotLock.lock()
        holidayCachedSnapshot = KRXHolidayLookupSnapshot(
            annualFixedMap: annualHolidays,
            specificDateMap: specificHolidays,
            annualSpecialScheduleMap: annualSpecials,
            specificSpecialScheduleMap: specificSpecials
        )
        holidaySnapshotLock.unlock()
    }
    /// 사용자가 직접 휴장일 또는 단축·지연 개장일을 등록·수정하는 메서드 (항상 source = "USER"로 보호됨)
    func upsertHoliday(
        date: Date,
        reason: String,
        isAnnualRecurring: Bool,
        isSpecialTradingDay: Bool = false,
        openHour: Int = 10,
        openMinute: Int = 0,
        liquidateHour: Int = 16,
        liquidateMinute: Int = 15,
        closeHour: Int = 16,
        closeMinute: Int = 30
    ) {
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedReason.isEmpty else { return }
        
        let key = formatDateKey(for: date, isAnnualRecurring: isAnnualRecurring)
        let context = modelContainer.mainContext
        
        if let existing = records.first(where: { $0.dateKey == key }) {
            existing.reason = trimmedReason
            existing.isAnnualRecurring = isAnnualRecurring
            existing.source = KRXHolidaySourceType.user
            existing.isSpecialTradingDay = isSpecialTradingDay
            existing.customOpenHour = openHour
            existing.customOpenMinute = openMinute
            existing.customLiquidateHour = liquidateHour
            existing.customLiquidateMinute = liquidateMinute
            existing.customCloseHour = closeHour
            existing.customCloseMinute = closeMinute
            existing.updatedAt = Date()
        } else {
            let newRecord = KRXHolidayRecord(
                dateKey: key,
                reason: trimmedReason,
                isAnnualRecurring: isAnnualRecurring,
                source: KRXHolidaySourceType.user,
                isSpecialTradingDay: isSpecialTradingDay,
                customOpenHour: openHour,
                customOpenMinute: openMinute,
                customLiquidateHour: liquidateHour,
                customLiquidateMinute: liquidateMinute,
                customCloseHour: closeHour,
                customCloseMinute: closeMinute
            )
            context.insert(newRecord)
        }
        
        if isAnnualRecurring, key.count == 5 {
            for dupApi in records where dupApi.source == KRXHolidaySourceType.kasiApi && dupApi.dateKey.hasSuffix("-\(key)") {
                context.delete(dupApi)
            }
        }
        
        try? context.save()
        reloadAll()
    }
    
    /// 기존 레코드의 휴장 사유, 매년 반복 여부, 단축개장 시각을 사용자가 수정하는 메서드 (항상 source = "USER"로 전환·보호)
    func updateRecord(
        _ record: KRXHolidayRecord,
        newReason: String,
        newIsAnnual: Bool,
        newIsSpecialTradingDay: Bool? = nil,
        openHour: Int? = nil,
        openMinute: Int? = nil,
        liquidateHour: Int? = nil,
        liquidateMinute: Int? = nil,
        closeHour: Int? = nil,
        closeMinute: Int? = nil
    ) {
        let trimmed = newReason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        
        let resolvedSpecial = newIsSpecialTradingDay ?? record.isSpecialTradingDay
        let resolvedOpenH = openHour ?? record.customOpenHour
        let resolvedOpenM = openMinute ?? record.customOpenMinute
        let resolvedLiqH = liquidateHour ?? record.customLiquidateHour
        let resolvedLiqM = liquidateMinute ?? record.customLiquidateMinute
        let resolvedCloseH = closeHour ?? record.customCloseHour
        let resolvedCloseM = closeMinute ?? record.customCloseMinute
        
        let context = modelContainer.mainContext
        let updatedKey: String
        if newIsAnnual && record.dateKey.count == 10 {
            updatedKey = String(record.dateKey.suffix(5))
        } else if !newIsAnnual && record.dateKey.count == 5 {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = seoulTimeZone
            let year = cal.component(.year, from: Date())
            updatedKey = "\(year)-\(record.dateKey)"
        } else {
            updatedKey = record.dateKey
        }
        
        if updatedKey != record.dateKey {
            context.delete(record)
            let replacement = KRXHolidayRecord(
                dateKey: updatedKey,
                reason: trimmed,
                isAnnualRecurring: newIsAnnual,
                source: KRXHolidaySourceType.user,
                isSpecialTradingDay: resolvedSpecial,
                customOpenHour: resolvedOpenH,
                customOpenMinute: resolvedOpenM,
                customLiquidateHour: resolvedLiqH,
                customLiquidateMinute: resolvedLiqM,
                customCloseHour: resolvedCloseH,
                customCloseMinute: resolvedCloseM
            )
            context.insert(replacement)
        } else {
            record.reason = trimmed
            record.isAnnualRecurring = newIsAnnual
            record.source = KRXHolidaySourceType.user
            record.isSpecialTradingDay = resolvedSpecial
            record.customOpenHour = resolvedOpenH
            record.customOpenMinute = resolvedOpenM
            record.customLiquidateHour = resolvedLiqH
            record.customLiquidateMinute = resolvedLiqM
            record.customCloseHour = resolvedCloseH
            record.customCloseMinute = resolvedCloseM
            record.updatedAt = Date()
        }
        
        if newIsAnnual, updatedKey.count == 5 {
            for dupApi in records where dupApi.source == KRXHolidaySourceType.kasiApi && dupApi.dateKey.hasSuffix("-\(updatedKey)") {
                context.delete(dupApi)
            }
        }
        
        try? context.save()
        reloadAll()
    }
    
    /// 지정된 레코드를 삭제하는 메서드
    func deleteRecord(_ record: KRXHolidayRecord) {
        let context = modelContainer.mainContext
        context.delete(record)
        try? context.save()
        reloadAll()
    }
    
    /// Date 값을 KST 기준 "MM-dd" 또는 "yyyy-MM-dd" 키 문자열로 변환하는 헬퍼 메서드
    func formatDateKey(for date: Date, isAnnualRecurring: Bool) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = seoulTimeZone
        formatter.dateFormat = isAnnualRecurring ? "MM-dd" : "yyyy-MM-dd"
        return formatter.string(from: date)
    }
    /// 하루 1회(또는 force == true 시 즉시) 사용자 지정 solYear로 한국천문연구원 특일 정보 OpenAPI를 호출해 SwiftData를 갱신하되,
    /// 사용자 등록("USER") 레코드(종일 휴장 및 단축개장 모두 포함)는 절대 오버라이트하거나 중복 추가하지 않는 메서드
    func syncFromKasiOpenApiIfNeeded(force: Bool = false, overrideTargetYear: Int? = nil) async {
        guard !isSyncingApi else { return }
        
        let sysSettings = SystemSettingsStore.current
        let endpointURL = sysSettings.kasiHolidayEndpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawKey = sysSettings.kasiHolidayApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetYear = overrideTargetYear ?? sysSettings.kasiHolidayTargetYear
        
        guard !endpointURL.isEmpty, !rawKey.isEmpty else {
            if force {
                lastApiSyncStatus = "시스템 설정에서 천문연구원 API 엔드포인트와 인증키를 먼저 입력해 주세요."
            }
            return
        }
        
        guard (2000...2100).contains(targetYear) else {
            if force {
                lastApiSyncStatus = "조회 대상 연도(solYear)는 2000 ~ 2100 사이여야 합니다."
            }
            return
        }
        
        let todayKST = formatDateKey(for: Date(), isAnnualRecurring: false)
        let syncSignature = "\(todayKST)_\(targetYear)"
        let yearPrefix = "\(targetYear)-"
        let hasTargetYearApiRecords = records.contains {
            $0.source == KRXHolidaySourceType.kasiApi && $0.dateKey.hasPrefix(yearPrefix)
        }
        
        if !force, hasTargetYearApiRecords, UserDefaults.standard.string(forKey: lastSyncDateDefaultsKey) == syncSignature {
            return
        }
        
        isSyncingApi = true
        defer { isSyncingApi = false }
        
        let outcome = await fetchHolidaysForYear(endpointURL: endpointURL, apiKey: rawKey, year: targetYear)
        let fetchedHolidayMap: [String: String]
        switch outcome {
        case .success(let yearMap):
            fetchedHolidayMap = yearMap
        case .failure(let err):
            lastApiSyncStatus = "천문연구원 특일 API 오류 (solYear=\(targetYear)): \(err.localizedDescription)"
            return
        }
        
        let context = modelContainer.mainContext
        let descriptor = FetchDescriptor<KRXHolidayRecord>()
        let allExisting = (try? context.fetch(descriptor)) ?? []
        
        let userRecords = allExisting.filter { $0.source == KRXHolidaySourceType.user }
        let userProtectedFullKeys = Set(userRecords.map { $0.dateKey })
        let userProtectedAnnualMonthDays = Set(
            userRecords
                .filter { $0.isAnnualRecurring && $0.dateKey.count == 5 }
                .map { $0.dateKey }
        )
        
        let isProtectedByUser: (String) -> Bool = { fullDateKey in
            if userProtectedFullKeys.contains(fullDateKey) {
                return true
            }
            if fullDateKey.count == 10 {
                let monthDaySuffix = String(fullDateKey.suffix(5))
                if userProtectedAnnualMonthDays.contains(monthDaySuffix) {
                    return true
                }
            }
            return false
        }
        
        for existingApiRecord in allExisting
        where existingApiRecord.source == KRXHolidaySourceType.kasiApi && existingApiRecord.dateKey.hasPrefix(yearPrefix) {
            if fetchedHolidayMap[existingApiRecord.dateKey] == nil || isProtectedByUser(existingApiRecord.dateKey) {
                context.delete(existingApiRecord)
            }
        }
        
        var appliedCount = 0
        var skippedProtectedCount = 0
        for (dateKey, dateName) in fetchedHolidayMap {
            if isProtectedByUser(dateKey) {
                skippedProtectedCount += 1
                continue
            }
            if let existingApi = allExisting.first(where: { $0.dateKey == dateKey && $0.source == KRXHolidaySourceType.kasiApi }) {
                existingApi.reason = dateName
                existingApi.isAnnualRecurring = false
                existingApi.isSpecialTradingDay = false
                existingApi.updatedAt = Date()
            } else {
                let record = KRXHolidayRecord(
                    dateKey: dateKey,
                    reason: dateName,
                    isAnnualRecurring: false,
                    source: KRXHolidaySourceType.kasiApi,
                    isSpecialTradingDay: false
                )
                context.insert(record)
            }
            appliedCount += 1
        }
        
        try? context.save()
        UserDefaults.standard.set(syncSignature, forKey: lastSyncDateDefaultsKey)
        reloadAll()
        
        lastApiSyncStatus = "천문연구원 특일 동기화 완료 (solYear=\(targetYear) · API 반영 \(appliedCount)건, 사용자 보호 \(skippedProtectedCount)건 제외)"
    }
    /// 지정 연도의 한국천문연구원 특일 정보(getRestDeInfo) XML 또는 JSON 응답을 조회·파싱하고 구체적 에러 사유를 반환하는 내부 메서드
    private func fetchHolidaysForYear(endpointURL: String, apiKey: String, year: Int) async -> Result<[String: String], Error> {
        let encodedServiceKey: String
        if apiKey.contains("%") {
            encodedServiceKey = apiKey
        } else {
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            encodedServiceKey = apiKey.addingPercentEncoding(withAllowedCharacters: allowed) ?? apiKey
        }
        
        let separator = endpointURL.contains("?") ? "&" : "?"
        let fullURLString = "\(endpointURL)\(separator)serviceKey=\(encodedServiceKey)&solYear=\(year)&numOfRows=100"
        guard let url = URL(string: fullURLString) else {
            return .failure(NSError(domain: "KasiApiError", code: -1, userInfo: [NSLocalizedDescriptionKey: "잘못된 엔드포인트 URL 형식"]))
        }
        
        var request = URLRequest(url: url)
        request.timeoutInterval = 12.0
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResp = response as? HTTPURLResponse else {
                return .failure(NSError(domain: "KasiApiError", code: -2, userInfo: [NSLocalizedDescriptionKey: "서버 HTTP 응답 없음"]))
            }
            guard httpResp.statusCode == 200 else {
                let bodyPreview = String(data: data.prefix(150), encoding: .utf8)?
                    .replacingOccurrences(of: "\n", with: " ") ?? ""
                return .failure(NSError(
                    domain: "KasiApiError",
                    code: httpResp.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "HTTP \(httpResp.statusCode) 오류 \(bodyPreview.isEmpty ? "" : "(\(bodyPreview))")"]
                ))
            }
            
            let xmlParser = KasiHolidayXMLParser()
            let parsedXML = xmlParser.parse(data: data)
            if let errMsg = parsedXML.errorMessage, !errMsg.isEmpty {
                return .failure(NSError(domain: "KasiApiError", code: -3, userInfo: [NSLocalizedDescriptionKey: errMsg]))
            }
            if parsedXML.didParseResponseTag {
                return .success(parsedXML.holidays)
            }
            
            if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let respObj = root["response"] as? [String: Any],
               let bodyObj = respObj["body"] as? [String: Any],
               let itemsObj = bodyObj["items"] as? [String: Any] {
                let rawItems = (itemsObj["item"] as? [[String: Any]]) ?? ((itemsObj["item"] as? [String: Any]).map { [$0] } ?? [])
                var jsonMap: [String: String] = [:]
                for item in rawItems {
                    let isHoliday = ((item["isHoliday"] as? String) ?? "N").uppercased()
                    guard isHoliday == "Y" else { continue }
                    let dateName = ((item["dateName"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let locStr = (item["locdate"] as? String) ?? ((item["locdate"] as? Int).map { "\($0)" } ?? "")
                    if let key = Self.formatLocdate(locStr), !dateName.isEmpty {
                        jsonMap[key] = dateName
                    }
                }
                return .success(jsonMap)
            }
            
            let preview = String(data: data.prefix(140), encoding: .utf8)?
                .replacingOccurrences(of: "\n", with: " ") ?? ""
            return .failure(NSError(domain: "KasiApiError", code: -4, userInfo: [NSLocalizedDescriptionKey: "알 수 없는 응답 형식 (\(preview))"]))
        } catch {
            return .failure(error)
        }
    }
    
    fileprivate nonisolated static func formatLocdate(_ raw: String) -> String? {
        let digits = raw.filter { $0.isNumber }
        guard digits.count == 8 else { return nil }
        return "\(digits.prefix(4))-\(digits.dropFirst(4).prefix(2))-\(digits.dropFirst(6).prefix(2))"
    }
}
/// 한국천문연구원 특일 정보 XML 응답 및 공공데이터포털 에러 코드 전용 파서 클래스
private final class KasiHolidayXMLParser: NSObject, XMLParserDelegate {
    private var holidays: [String: String] = [:]
    private var errorMessage: String?
    private var didParseResponseTag: Bool = false
    
    private var currentText: String = ""
    private var inItem: Bool = false
    private var tempLocdate: String = ""
    private var tempDateName: String = ""
    private var tempIsHoliday: String = ""
    private var tempResultCode: String = ""
    private var tempResultMsg: String = ""
    private var tempReturnReasonCode: String = ""
    private var tempErrMsg: String = ""
    
    func parse(data: Data) -> (holidays: [String: String], errorMessage: String?, didParseResponseTag: Bool) {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        
        if errorMessage == nil {
            if !tempReturnReasonCode.isEmpty || !tempErrMsg.isEmpty {
                let codePart = tempReturnReasonCode.isEmpty ? "" : "[\(tempReturnReasonCode)] "
                errorMessage = "\(codePart)\(tempErrMsg)".trimmingCharacters(in: .whitespaces)
            } else if !tempResultCode.isEmpty && tempResultCode != "00" {
                errorMessage = "[\(tempResultCode)] \(tempResultMsg)"
            }
        }
        return (holidays, errorMessage, didParseResponseTag)
    }
    
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        currentText = ""
        if elementName == "response" || elementName == "OpenAPI_ServiceResponse" {
            didParseResponseTag = true
        } else if elementName == "item" {
            inItem = true
            tempLocdate = ""
            tempDateName = ""
            tempIsHoliday = ""
        }
    }
    
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }
    
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if inItem {
            switch elementName {
            case "locdate": tempLocdate = trimmed
            case "dateName": tempDateName = trimmed
            case "isHoliday": tempIsHoliday = trimmed
            case "item":
                if tempIsHoliday.uppercased() == "Y",
                   let key = KRXHolidayStore.formatLocdate(tempLocdate),
                   !tempDateName.isEmpty {
                    if let prev = holidays[key], !prev.contains(tempDateName) {
                        holidays[key] = "\(prev) · \(tempDateName)"
                    } else {
                        holidays[key] = tempDateName
                    }
                }
                inItem = false
            default:
                break
            }
        } else {
            switch elementName {
            case "resultCode": tempResultCode = trimmed
            case "resultMsg": tempResultMsg = trimmed
            case "returnReasonCode": tempReturnReasonCode = trimmed
            case "errMsg": tempErrMsg = trimmed
            default:
                break
            }
        }
        currentText = ""
    }
}
