// [블럭 1/1]
// ============================================================================
// 파일명: LocalStockMasterDatabase.swift
// 설명: 통합 SwiftData 저장소(AppPersistentSwiftDataStore) 및 인메모리 캐시를 통해 전 종목 마스터·NXT 지원 여부를 관리하는 액터 모듈
// 변경이력:
// 1. 2026-12-26 01:12, 전 종목 메타데이터 저장·조회 및 NXT 거래 가능 여부 판별 초기 구현
// 2. 2026-12-27 22:34, 저장소를 통합 SwiftData(AppPersistentSwiftDataStore)로 이전하고 기존 stock_master_db.json 자동 마이그레이션 적용
// ============================================================================

import Foundation

/// 레거시 JSON 마이그레이션 호환용 전 종목 마스터 스냅샷 구조체
nonisolated struct StockMasterDBRecord: Codable, Sendable {
    let syncDateKST: String
    let updatedAt: Date
    let items: [StockSearchItem]
}

/// 코스피·코스닥 전 종목 마스터 SwiftData 연동 데이터베이스 관리 액터
actor LocalStockMasterDatabase {
    static let shared = LocalStockMasterDatabase()
    
    private let legacyFileURL: URL
    private let seoulTimeZone = TimeZone(identifier: "Asia/Seoul")!
    private var cachedItemMap: [String: StockSearchItem] = [:]
    private var cachedSyncDateKST: String = ""
    
    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dirURL = appSupport.appendingPathComponent("KiwoomDayTrader", isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        self.legacyFileURL = dirURL.appendingPathComponent("stock_master_db.json")
    }
    
    /// 통합 SwiftData 저장소 파일의 실제 경로(URL)를 반환하는 메서드
    func databaseFileURL() async -> URL {
        return await MainActor.run {
            AppPersistentSwiftDataStore.storeFileURL
        }
    }
    
    /// 현재 한국 표준시(KST) 기준 오늘 날짜 문자열(yyyy-MM-dd)을 반환하는 메서드
    func todayKSTDateString() -> String {
        let formatter = DateFormatter()
        formatter.timeZone = seoulTimeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
    
    /// 통합 SwiftData 저장소에서 전 종목 레코드를 읽어 반환하고 메모리 캐시를 갱신하는 메서드 (최초 1회 레거시 JSON 자동 이관)
    func loadRecord() async -> (syncDateKST: String, items: [StockSearchItem])? {
        if let swiftDataRecord = await MainActor.run(body: { AppPersistentSwiftDataStore.loadStockMaster() }),
           !swiftDataRecord.items.isEmpty {
            updateMemoryCache(items: swiftDataRecord.items, syncDateKST: swiftDataRecord.syncDateKST)
            return swiftDataRecord
        }
        
        // 기존 stock_master_db.json 파일이 남아 있으면 SwiftData로 자동 이관
        if FileManager.default.fileExists(atPath: legacyFileURL.path),
           let data = try? Data(contentsOf: legacyFileURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let legacyRecord = try? decoder.decode(StockMasterDBRecord.self, from: data),
               !legacyRecord.items.isEmpty {
                try? await MainActor.run {
                    try AppPersistentSwiftDataStore.saveStockMaster(
                        items: legacyRecord.items,
                        syncDateKST: legacyRecord.syncDateKST
                    )
                }
                updateMemoryCache(items: legacyRecord.items, syncDateKST: legacyRecord.syncDateKST)
                return (legacyRecord.syncDateKST, legacyRecord.items)
            }
        }
        
        return nil
    }
    
    /// 특정 종목코드가 넥스트레이드(NXT) 거래 가능 종목(nxtEnable == "Y")인지 확인하는 메서드
    func isNXTEnabled(for symbol: String) async -> Bool {
        if cachedItemMap.isEmpty {
            _ = await loadRecord()
        }
        guard !cachedItemMap.isEmpty else { return true }
        guard let item = cachedItemMap[symbol] else { return false }
        return item.nxtEnable.uppercased() == "Y"
    }
    
    /// 오늘(KST) 날짜 기준으로 이미 충분한 전 종목(500개 이상)과 시가총액 데이터가 동기화되어 있는지 확인하는 메서드
    func isSyncedToday() async -> Bool {
        guard let record = await loadRecord(), record.items.count >= 500 else { return false }
        let hasMarketCapData = record.items.contains { $0.marketCap > 0 }
        return record.syncDateKST == todayKSTDateString() && hasMarketCapData
    }
    
    /// 조회된 전 종목 마스터 리스트를 오늘 날짜와 함께 통합 SwiftData 저장소에 저장하고 메모리 캐시를 갱신하는 메서드
    func saveMasterItems(_ items: [StockSearchItem]) async throws {
        let syncDate = todayKSTDateString()
        try await MainActor.run {
            try AppPersistentSwiftDataStore.saveStockMaster(items: items, syncDateKST: syncDate)
        }
        updateMemoryCache(items: items, syncDateKST: syncDate)
    }
    
    private func updateMemoryCache(items: [StockSearchItem], syncDateKST: String) {
        var map: [String: StockSearchItem] = [:]
        for item in items {
            map[item.symbol] = item
        }
        self.cachedItemMap = map
        self.cachedSyncDateKST = syncDateKST
    }
}
