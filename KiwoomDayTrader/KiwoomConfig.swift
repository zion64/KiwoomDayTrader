// [KiwoomConfig.swift - 블럭 1/4]
// ============================================================================
// 파일명: KiwoomConfig.swift
// 설명: JSON 파일(KiwoomEndpoints.json) 기반 1:N(엔드포인트:TR) 동적 매핑 저장소 및 KiwoomConfig.getURL(_:), 공식 WebSocket URL(/api/websocket) 제공 모듈
// 변경이력:
// 1. 2026-12-25 20:16, SystemSettingsStore에서 동적으로 서버 URL과 WebSocket 접속 경로를 조립해 제공하는 설정 브릿지 초기 구현
// 2. 2026-12-31 17:20, KiwoomEndpoints.json 기반 1:N(엔드포인트:TR, 단일 TR 유일 소속 보장) 동적 레코드 관리 및 KiwoomConfig.getURL(_:) 구현
// 3. 2026-12-31 17:42, 최신 키움 REST API 포털 공식 가이드에 맞춰 실시간시세 WebSocket URL 경로를 /api/websocket으로 수정
// 4. 2026-12-31 18:25, 외부 공개 창구를 getURL(_:isMockTrading:) 및 webSocketURL(isMockTrading:) 2개로 단일화하고 내부 조립 함수는 모두 private 캡슐화
// ============================================================================

import Foundation

/// 키움 REST API 카테고리별 고유 엔드포인트 및 소속 TR 목록(1:N) 레코드 모델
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
// [KiwoomConfig.swift - 블럭 2/4]
/// KiwoomEndpoints.json 파일을 관리하고 1개의 TR이 오직 1개의 엔드포인트에만 소속되도록 보장하는 스레드 안전 저장소
nonisolated enum KiwoomEndpointStore {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var cachedRecords: [KiwoomEndpointRecord]?
    
    /// 앱 최초 실행 및 초기화 시 KiwoomEndpoints.json에 기본 세팅되는 키움 공식 카테고리별 엔드포인트 목록
    static let defaultRecords: [KiwoomEndpointRecord] = [
        KiwoomEndpointRecord(categoryName: "OAuth 인증", path: "/oauth2/token", trCodes: ["au10001", "au10002"]),
        KiwoomEndpointRecord(categoryName: "시세", path: "/api/dostk/mrkcond", trCodes: ["ka10004", "ka10005", "ka10006", "ka10007"]),
        KiwoomEndpointRecord(categoryName: "종목정보", path: "/api/dostk/stkinfo", trCodes: ["ka10001", "ka10003", "ka10099"]),
        KiwoomEndpointRecord(categoryName: "업종", path: "/api/dostk/sect", trCodes: ["ka20001", "ka20002", "ka20003"]),
        KiwoomEndpointRecord(categoryName: "차트", path: "/api/dostk/chart", trCodes: ["ka10080", "ka10081"]),
        KiwoomEndpointRecord(categoryName: "주문", path: "/api/dostk/ordr", trCodes: ["kt10000", "kt10001", "kt10002", "kt10003"]),
        KiwoomEndpointRecord(categoryName: "계좌", path: "/api/dostk/acnt", trCodes: ["kt00004", "kt00001", "kt00005"])
    ]
    
    /// 영구 보관되는 KiwoomEndpoints.json 파일 경로를 반환하는 계산 프로퍼티
    static var jsonFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? FileManager.default.temporaryDirectory
        let dirURL = appSupport.appendingPathComponent("KiwoomDayTrader", isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        return dirURL.appendingPathComponent("KiwoomEndpoints.json")
    }
    
    /// 메모리 캐시 또는 KiwoomEndpoints.json에서 최신 엔드포인트 레코드 목록을 조회하는 메서드 (없으면 기본 JSON 자동 생성)
    static func loadRecords() -> [KiwoomEndpointRecord] {
        lock.lock()
        if let cached = cachedRecords {
            lock.unlock()
            return cached
        }
        lock.unlock()
        
        let fileURL = jsonFileURL
        var loaded: [KiwoomEndpointRecord]?
        if FileManager.default.fileExists(atPath: fileURL.path),
           let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([KiwoomEndpointRecord].self, from: data),
           !decoded.isEmpty {
            loaded = enforceSingleTROwnership(decoded)
        }
        
        let finalRecords = loaded ?? defaultRecords
        if loaded == nil {
            writeRecordsToDisk(finalRecords)
        }
        
        lock.lock()
        cachedRecords = finalRecords
        lock.unlock()
        return finalRecords
    }
    // [KiwoomConfig.swift - 블럭 3/4]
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
    
    /// KiwoomEndpoints.json을 초기 기본 레코드로 복원하는 메서드
    static func resetToDefault() -> [KiwoomEndpointRecord] {
        let defaults = defaultRecords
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
// [KiwoomConfig.swift - 블럭 4/4]
/// 키움증권 REST API 및 WebSocket 접속 URL을 단일 진입점으로 해석해 반환하는 캡슐화된 설정 열거형
nonisolated enum KiwoomConfig {
    /// 카테고리명(예: "시세") 또는 TR 코드(예: "ka10004")와 모의/실전 여부를 받아 완성된 REST 요청 URL 문자열을 반환하는 유일한 REST 공개 메서드
    static func getURL(_ categoryOrTR: String, isMockTrading: Bool? = nil) -> String {
        let resolvedMock = isMockTrading ?? false
        let base = baseURL(isMockTrading: resolvedMock)
        let path = endpointPath(forKey: categoryOrTR)
        guard !path.isEmpty else { return base }
        return base + path
    }
    
    /// 실전투자 / 모의투자 구분에 따른 공식 WebSocket 접속 전체 URL(/api/websocket 포함)을 반환하는 유일한 WebSocket 공개 메서드
    static func webSocketURL(isMockTrading: Bool) -> String {
        let settings = SystemSettingsStore.current
        let raw = isMockTrading ? settings.mockWebSocketURL : settings.productionWebSocketURL
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("/api/websocket") {
            return trimmed
        }
        if trimmed.hasSuffix("/api/dostk/websocket") {
            return trimmed.replacingOccurrences(of: "/api/dostk/websocket", with: "/api/websocket")
        }
        return trimmed + "/api/websocket"
    }
    
    /// 카테고리명 또는 TR 코드에 해당하는 상대 경로(endpoint path)를 JSON에서 조회하는 내부 전용 헬퍼 메서드
    private static func endpointPath(forKey key: String) -> String {
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerKey = cleanKey.lowercased()
        let records = KiwoomEndpointStore.loadRecords()
        
        if let byCategory = records.first(where: { $0.categoryName.caseInsensitiveCompare(cleanKey) == .orderedSame }) {
            return byCategory.path
        }
        if let byTR = records.first(where: { $0.trCodes.contains(lowerKey) }) {
            return byTR.path
        }
        return ""
    }
    
    /// 실전투자 / 모의투자 구분에 따른 현재 설정된 REST API 기본 도메인을 반환하는 내부 전용 헬퍼 메서드
    private static func baseURL(isMockTrading: Bool) -> String {
        let settings = SystemSettingsStore.current
        let raw = isMockTrading ? settings.mockRestBaseURL : settings.productionRestBaseURL
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
