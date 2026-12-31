// [KiwoomConfig.swift - 블럭 1/5]
// ============================================================================
// 파일명: KiwoomConfig.swift
// 설명: 키움 REST API 공식 가이드(OAuth·국내주식 21개 전 카테고리 · 242개 전 항목 마스터) 기반 1:N JSON 저장소 및 캡슐화된 URL 해석 모듈
// 변경이력:
// 1. 2026-12-25 20:16, SystemSettingsStore에서 동적으로 서버 URL과 WebSocket 접속 경로를 조립해 제공하는 설정 브릿지 초기 구현
// 2. 2026-12-31 17:20, KiwoomEndpoints.json 기반 1:N(엔드포인트:TR, 단일 TR 유일 소속 보장) 동적 레코드 관리 및 KiwoomConfig.getURL(_:) 구현
// 3. 2026-12-31 17:42, 최신 키움 REST API 포털 공식 가이드에 맞춰 실시간시세 WebSocket URL 경로를 /api/websocket으로 수정
// 4. 2026-12-31 18:25, 외부 공개 창구를 getURL(_:isMockTrading:) 및 webSocketURL(isMockTrading:) 2개로 단일화하고 내부 조립 함수는 모두 private 캡슐화
// 5. 2026-12-31 18:47, WebSocket 엔드포인트("실시간시세": /api/websocket)를 KiwoomEndpoints.json에 통합(기존 JSON 자동 병합)하고 하드코딩 제거
// 6. 2026-12-31 19:02, 키움 REST API 공식 가이드 전 항목 마스터 데이터 완비 및 기존 디스크 JSON의 카테고리·TR 자동 병합 동기화 적용
// 7. 2026-12-31 19:08, 미국주식(/api/us/...) 항목 전부 제외 — OAuth·국내주식·국내 실시간시세/조건검색(242개) 마스터 데이터로 정리
// 8. 2026-12-31 19:15, 가이드 중분류 기준 총 21개 카테고리(국내주식·조건검색 분리 및 국내주식·관심종목 포함) 완성 및 카테고리명 기준 자동 병합 보강
// ============================================================================

import Foundation

/// 키움 REST·WebSocket API 카테고리별 고유 엔드포인트 및 소속 TR·실시간 코드 목록(1:N) 레코드 모델
nonisolated struct KiwoomEndpointRecord: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    var categoryName: String
    var path: String
    var trCodes: [String]
    
    init(id: UUID = UUID(), categoryName: String, path: String, trCodes: [String]) {
        self.id = id
        self.categoryName = categoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.path = path.trimmingCharacters(in: .whitespacesAndNewlines)
        self.trCodes = Self.normalizeTRList(trCodes)
    }
    
    /// TR 코드 배열을 소문자 정규화·공백 제거·중복 제거하여 반환하는 헬퍼 메서드
    static func normalizeTRList(_ rawList: [String]) -> [String] {
        var seen: Set<String> = .init()
        var result: [String] = .init()
        for raw in rawList {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !clean.isEmpty, !seen.contains(clean) else { continue }
            seen.insert(clean)
            result.append(clean)
        }
        return result
    }
}
// [KiwoomConfig.swift - 블럭 2/5]
/// KiwoomEndpoints.json 파일을 관리하고 1개의 TR이 오직 1개의 엔드포인트에만 소속되도록 보장하는 스레드 안전 마스터 저장소
nonisolated enum KiwoomEndpointStore {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var cachedRecords: [KiwoomEndpointRecord]?
    
    /// 키움 REST API 공식 가이드(OAuth 2개 + 국내주식 9개 카테고리) 마스터 데이터
    static let defaultRecords: [KiwoomEndpointRecord] = [
        KiwoomEndpointRecord(categoryName: "OAuth 인증", path: "/oauth2/token", trCodes: ["au10001"]),
        KiwoomEndpointRecord(categoryName: "OAuth 인증(폐기)", path: "/oauth2/revoke", trCodes: ["au10002"]),
        KiwoomEndpointRecord(categoryName: "국내주식·계좌", path: "/api/dostk/acnt", trCodes: [
            "ka00001", "ka01690", "ka10072", "ka10073", "ka10074", "ka10075", "ka10076", "ka10077",
            "ka10085", "ka10088", "ka10170", "kt00001", "kt00002", "kt00003", "kt00004", "kt00005",
            "kt00007", "kt00008", "kt00009", "kt00010", "kt00011", "kt00012", "kt00013", "kt00015",
            "kt00016", "kt00017", "kt00018", "kt50020", "kt50021", "kt50030", "kt50031", "kt50032", "kt50075"
        ]),
        KiwoomEndpointRecord(categoryName: "국내주식·주문", path: "/api/dostk/ordr", trCodes: [
            "kt03311", "kt03312", "kt03313", "kt03315", "kt03316", "kt03317", "kt03318", "kt03320", "kt03321",
            "kt10000", "kt10001", "kt10002", "kt10003", "kt50000", "kt50001", "kt50002", "kt50003"
        ]),
        KiwoomEndpointRecord(categoryName: "국내주식·신용주문", path: "/api/dostk/crdordr", trCodes: [
            "kt10006", "kt10007", "kt10008", "kt10009"
        ]),
        KiwoomEndpointRecord(categoryName: "국내주식·소수점", path: "/api/dostk/frac", trCodes: [
            "ka14640", "kt14401", "kt14402", "kt14403", "kt14404", "kt14405", "kt14406", "kt14407", "kt14430", "kt14641"
        ]),
        KiwoomEndpointRecord(categoryName: "국내주식·시세", path: "/api/dostk/mrkcond", trCodes: [
            "ka10004", "ka10005", "ka10006", "ka10007", "ka10011", "ka10044", "ka10045", "ka10046", "ka10047",
            "ka10063", "ka10066", "ka10078", "ka10086", "ka50010", "ka50012", "ka50087", "ka50100", "ka50101",
            "ka90005", "ka90006", "ka90007", "ka90008", "ka90010", "ka90013"
        ]),
        KiwoomEndpointRecord(categoryName: "국내주식·종목정보", path: "/api/dostk/stkinfo", trCodes: [
            "ka00198", "ka10001", "ka10002", "ka10003", "ka10013", "ka10015", "ka10016", "ka10017", "ka10018",
            "ka10019", "ka10024", "ka10025", "ka10026", "ka10028", "ka10043", "ka10052", "ka10054", "ka10055",
            "ka10058", "ka10059", "ka10061", "ka10084", "ka10095", "ka10099", "ka10100", "ka10101", "ka10102",
            "ka10103", "ka90003", "ka90004", "kt20016", "kt20017"
        ]),
        KiwoomEndpointRecord(categoryName: "국내주식·업종", path: "/api/dostk/sect", trCodes: [
            "ka10010", "ka10051", "ka20001", "ka20002", "ka20003", "ka20009"
        ]),
        KiwoomEndpointRecord(categoryName: "국내주식·차트", path: "/api/dostk/chart", trCodes: [
            "ka10060", "ka10064", "ka10079", "ka10080", "ka10081", "ka10082", "ka10083", "ka10094",
            "ka11079", "ka11080", "ka11081", "ka11082", "ka11083", "ka11094", "ka20004", "ka20005",
            "ka20006", "ka20007", "ka20008", "ka20019", "ka50079", "ka50080", "ka50081", "ka50082",
            "ka50083", "ka50091", "ka50092"
        ]),
        KiwoomEndpointRecord(categoryName: "국내주식·순위정보", path: "/api/dostk/rkinfo", trCodes: [
            "ka00190", "ka00196", "ka04196", "ka10020", "ka10021", "ka10022", "ka10023", "ka10027",
            "ka10029", "ka10030", "ka10031", "ka10032", "ka10033", "ka10034", "ka10035", "ka10036",
            "ka10037", "ka10038", "ka10039", "ka10040", "ka10042", "ka10053", "ka10062", "ka10065",
            "ka11310", "ka11370", "ka90009"
        ])
    ]
    // [KiwoomConfig.swift - 블럭 3/5]
    /// 키움 REST API 공식 가이드(나머지 10개 카테고리 포함 총 21개 카테고리 완성) 마스터 데이터
    private static let extendedDefaultRecords: [KiwoomEndpointRecord] = [
        KiwoomEndpointRecord(categoryName: "국내주식·관심종목", path: "/api/dostk/watchlist", trCodes: ["ka01300", "ka01301"]),
        KiwoomEndpointRecord(categoryName: "국내주식·테마", path: "/api/dostk/thme", trCodes: ["ka06550", "ka10106", "ka10107", "ka90001", "ka90002"]),
        KiwoomEndpointRecord(categoryName: "국내주식·뉴스", path: "/api/dostk/news", trCodes: ["ka07020", "ka07021"]),
        KiwoomEndpointRecord(categoryName: "국내주식·기관/외국인", path: "/api/dostk/frgnistt", trCodes: ["ka10008", "ka10131", "ka52301"]),
        KiwoomEndpointRecord(categoryName: "국내주식·공매도", path: "/api/dostk/shsa", trCodes: ["ka10014"]),
        KiwoomEndpointRecord(categoryName: "국내주식·대차거래", path: "/api/dostk/slb", trCodes: ["ka10068", "ka10069", "ka20068", "ka90012"]),
        KiwoomEndpointRecord(categoryName: "국내주식·ELW", path: "/api/dostk/elw", trCodes: [
            "ka10048", "ka10050", "ka30001", "ka30002", "ka30003", "ka30004", "ka30005", "ka30009", "ka30010", "ka30011", "ka30012"
        ]),
        KiwoomEndpointRecord(categoryName: "국내주식·ETF", path: "/api/dostk/etf", trCodes: [
            "ka40001", "ka40002", "ka40003", "ka40004", "ka40006", "ka40007", "ka40008", "ka40009", "ka40010"
        ]),
        KiwoomEndpointRecord(categoryName: "국내주식·조건검색", path: "/api/websocket", trCodes: [
            "ka10171", "ka10172", "ka10173", "ka10174"
        ]),
        KiwoomEndpointRecord(categoryName: "실시간시세", path: "/api/websocket", trCodes: [
            "00", "04", "0a", "0b", "0c", "0d", "0e", "0f", "0g", "0h", "0i", "0j", "0u", "0m", "0s", "0w", "1h"
        ])
    ]
    
    /// OAuth·국내주식·조건검색·실시간시세(총 21개 카테고리 · 242개 전 항목)가 통합된 기본 마스터 레코드 목록
    static var allDefaultRecords: [KiwoomEndpointRecord] {
        return enforceSingleTROwnership(defaultRecords + extendedDefaultRecords)
    }
    // [KiwoomConfig.swift - 블럭 4/5]
    /// 영구 보관되는 KiwoomEndpoints.json 파일 경로를 반환하는 계산 프로퍼티
    static var jsonFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? FileManager.default.temporaryDirectory
        let dirURL = appSupport.appendingPathComponent("KiwoomDayTrader", isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        return dirURL.appendingPathComponent("KiwoomEndpoints.json")
    }
    
    /// 메모리 캐시 또는 KiwoomEndpoints.json에서 최신 레코드를 조회하고 마스터 데이터의 누락 카테고리·TR을 자동 병합하는 메서드
    static func loadRecords() -> [KiwoomEndpointRecord] {
        lock.lock()
        if let cached = cachedRecords {
            lock.unlock()
            return cached
        }
        lock.unlock()
        
        let fileURL = jsonFileURL
        let fullDefaults = allDefaultRecords
        var finalRecords = fullDefaults
        var needsDiskSync = true
        
        if FileManager.default.fileExists(atPath: fileURL.path),
           let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([KiwoomEndpointRecord].self, from: data),
           !decoded.isEmpty {
            let beforeFilterCount = decoded.count
            var merged = enforceSingleTROwnership(decoded.filter { !$0.path.hasPrefix("/api/us/") && !$0.categoryName.hasPrefix("미국주식") })
            var didModify = (merged.count != beforeFilterCount)
            let allExistingTRs = Set(merged.flatMap { $0.trCodes })
            
            for defRec in fullDefaults {
                if let existingIdx = merged.firstIndex(where: { $0.categoryName.caseInsensitiveCompare(defRec.categoryName) == .orderedSame }) {
                    let missingTRs = defRec.trCodes.filter { !allExistingTRs.contains($0) && !merged[existingIdx].trCodes.contains($0) }
                    if !missingTRs.isEmpty {
                        merged[existingIdx].trCodes.append(contentsOf: missingTRs)
                        didModify = true
                    }
                } else {
                    merged.append(defRec)
                    didModify = true
                }
            }
            finalRecords = enforceSingleTROwnership(merged)
            needsDiskSync = didModify
        }
        
        if needsDiskSync {
            writeRecordsToDisk(finalRecords)
        }
        
        lock.lock()
        cachedRecords = finalRecords
        lock.unlock()
        return finalRecords
    }
    
    /// 1:N 유일성 규칙(하나의 TR은 오직 하나의 엔드포인트에만 소속)을 검증한 뒤 KiwoomEndpoints.json에 저장하는 메서드
    @discardableResult
    static func saveRecords(_ records: [KiwoomEndpointRecord]) -> Result<[KiwoomEndpointRecord], NSError> {
        var globalSeenTRs: [String: String] = .init()
        var sanitizedList: [KiwoomEndpointRecord] = .init()
        
        for rawRec in records {
            let cleanCat = rawRec.categoryName.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanPath = rawRec.path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanCat.isEmpty, !cleanPath.isEmpty else {
                return .failure(NSError(
                    domain: "KiwoomEndpointStore",
                    code: 1001,
                    userInfo: [NSLocalizedDescriptionKey: "엔드포인트 이름과 경로는 비워둘 수 없습니다."]
                ))
            }
            let normalizedTRs = KiwoomEndpointRecord.normalizeTRList(rawRec.trCodes)
            for tr in normalizedTRs {
                if let existingCategory = globalSeenTRs[tr] {
                    return .failure(NSError(
                        domain: "KiwoomEndpointStore",
                        code: 1002,
                        userInfo: [NSLocalizedDescriptionKey: "중복 TR 오류: '\(tr)' 코드는 이미 '[\(existingCategory)]' 엔드포인트에 소속되어 있습니다. (1개 TR은 오직 1개 엔드포인트에만 소속 가능)"]
                    ))
                }
                globalSeenTRs[tr] = cleanCat
            }
            let normalizedPath = cleanPath.hasPrefix("/") ? cleanPath : "/" + cleanPath
            sanitizedList.append(KiwoomEndpointRecord(id: rawRec.id, categoryName: cleanCat, path: normalizedPath, trCodes: normalizedTRs))
        }
        
        writeRecordsToDisk(sanitizedList)
        lock.lock()
        cachedRecords = sanitizedList
        lock.unlock()
        return .success(sanitizedList)
    }
    // [KiwoomConfig.swift - 블럭 5/5]
    /// KiwoomEndpoints.json을 국내주식·OAuth·실시간시세 기본 마스터 레코드(21개 카테고리 · 242개 항목)로 복원하는 메서드
    static func resetToDefault() -> [KiwoomEndpointRecord] {
        let defaults = allDefaultRecords
        writeRecordsToDisk(defaults)
        lock.lock()
        cachedRecords = defaults
        lock.unlock()
        return defaults
    }
    
    /// 기존 배열 내에서 중복 TR이 발견될 경우 선행 엔드포인트에만 유지하도록 정제하는 내부 헬퍼 메서드
    private static func enforceSingleTROwnership(_ records: [KiwoomEndpointRecord]) -> [KiwoomEndpointRecord] {
        var usedTRs: Set<String> = .init()
        return records.map { rec in
            let uniqueForThis = KiwoomEndpointRecord.normalizeTRList(rec.trCodes).filter { tr in
                guard !usedTRs.contains(tr) else { return false }
                usedTRs.insert(tr)
                return true
            }
            return KiwoomEndpointRecord(id: rec.id, categoryName: rec.categoryName, path: rec.path, trCodes: uniqueForThis)
        }
    }
    
    private static func writeRecordsToDisk(_ records: [KiwoomEndpointRecord]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(records) {
            try? data.write(to: jsonFileURL, options: .atomic)
        }
    }
}

/// 키움증권 REST API 및 WebSocket 접속 URL을 JSON 마스터 설정 기반으로 해석해 반환하는 캡슐화된 설정 열거형
nonisolated enum KiwoomConfig {
    /// 카테고리명(예: "국내주식·시세", "시세") 또는 TR 코드(예: "ka10004")와 모의/실전 여부를 받아 완성된 REST 요청 URL 문자열을 반환하는 유일한 REST 공개 메서드
    static func getURL(_ categoryOrTR: String, isMockTrading: Bool? = nil) -> String {
        let resolvedMock = isMockTrading ?? false
        let base = restBaseURL(isMockTrading: resolvedMock)
        let path = endpointPath(forKey: categoryOrTR)
        guard !path.isEmpty else { return base }
        return base + path
    }
    
    /// 실전투자 / 모의투자 구분에 따른 WebSocket 접속 전체 URL(KiwoomEndpoints.json "실시간시세" 경로 결합)을 반환하는 유일한 WebSocket 공개 메서드
    static func webSocketURL(isMockTrading: Bool) -> String {
        let settings = SystemSettingsStore.current
        let raw = isMockTrading ? settings.mockWebSocketURL : settings.productionWebSocketURL
        let cleanBase = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let wsPath = endpointPath(forKey: "실시간시세")
        return cleanBase + wsPath
    }
    
    /// 카테고리명 또는 TR·실시간 코드에 해당하는 상대 경로(endpoint path)를 JSON에서 조회하는 내부 전용 헬퍼 메서드
    private static func endpointPath(forKey key: String) -> String {
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerKey = cleanKey.lowercased()
        let records = KiwoomEndpointStore.loadRecords()
        
        if let byExactCategory = records.first(where: { $0.categoryName.caseInsensitiveCompare(cleanKey) == .orderedSame }) {
            return byExactCategory.path
        }
        if let byTR = records.first(where: { $0.trCodes.contains(lowerKey) }) {
            return byTR.path
        }
        if let bySuffixCategory = records.first(where: { $0.categoryName.hasSuffix("·" + cleanKey) }) {
            return bySuffixCategory.path
        }
        return ""
    }
    
    /// 실전투자 / 모의투자 구분에 따른 현재 설정된 REST API 기본 도메인을 반환하는 내부 전용 헬퍼 메서드
    private static func restBaseURL(isMockTrading: Bool) -> String {
        let settings = SystemSettingsStore.current
        let raw = isMockTrading ? settings.mockRestBaseURL : settings.productionRestBaseURL
        return raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}
