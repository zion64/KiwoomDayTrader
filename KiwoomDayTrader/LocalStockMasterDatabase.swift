// ============================================================================
// 파일명: LocalStockMasterDatabase.swift
// 생성일시: 2026-12-26 01:12:00
// 설명: 전 종목 메타데이터 저장·조회 및 특정 종목의 NXT 거래 가능 여부(nxtEnable == "Y")를 스레드 안전하게 판별하는 모듈
// ============================================================================

import Foundation

/// 로컬 파일 DB에 저장되는 전 종목 마스터 스냅샷 구조체
nonisolated struct StockMasterDBRecord: Codable, Sendable {
    let syncDateKST: String
    let updatedAt: Date
    let items: [StockSearchItem]
}

/// 코스피·코스닥 전 종목 마스터 로컬 파일 데이터베이스 관리 액터
actor LocalStockMasterDatabase {
    static let shared = LocalStockMasterDatabase()
    
    private let fileURL: URL
    private let seoulTimeZone = TimeZone(identifier: "Asia/Seoul")!
    private var cachedItemMap: [String: StockSearchItem] = [:]
    
    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dirURL = appSupport.appendingPathComponent("KiwoomDayTrader", isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        self.fileURL = dirURL.appendingPathComponent("stock_master_db.json")
    }
    
    /// 로컬 전 종목 DB 파일의 실제 저장 경로(URL)를 반환하는 메서드
    func databaseFileURL() -> URL {
        return fileURL
    }
    
    /// 현재 한국 표준시(KST) 기준 오늘 날짜 문자열(yyyy-MM-dd)을 반환하는 메서드
    func todayKSTDateString() -> String {
        let formatter = DateFormatter()
        formatter.timeZone = seoulTimeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
    
    /// 로컬 DB 파일에서 저장된 전 종목 레코드를 읽어 반환하고 메모리 캐시를 갱신하는 메서드
    func loadRecord() -> (syncDateKST: String, items: [StockSearchItem])? {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let record = try? decoder.decode(StockMasterDBRecord.self, from: data) else {
            return nil
        }
        var map: [String: StockSearchItem] = [:]
        for item in record.items {
            map[item.symbol] = item
        }
        self.cachedItemMap = map
        return (record.syncDateKST, record.items)
    }
    
    /// 특정 종목코드가 넥스트레이드(NXT) 거래 가능 종목(nxtEnable == "Y")인지 확인하는 메서드
    func isNXTEnabled(for symbol: String) -> Bool {
        if cachedItemMap.isEmpty {
            _ = loadRecord()
        }
        // DB가 아직 한 번도 동기화되지 않은 초기 상태라면 차단하지 않고 허용
        guard !cachedItemMap.isEmpty else { return true }
        guard let item = cachedItemMap[symbol] else { return false }
        return item.nxtEnable.uppercased() == "Y"
    }
    
    /// 오늘(KST) 날짜 기준으로 이미 충분한 전 종목(500개 이상)과 시가총액 데이터가 동기화되어 있는지 확인하는 메서드
    func isSyncedToday() -> Bool {
        guard let record = loadRecord(), record.items.count >= 500 else { return false }
        let hasMarketCapData = record.items.contains { $0.marketCap > 0 }
        return record.syncDateKST == todayKSTDateString() && hasMarketCapData
    }
    
    /// 조회된 전 종목 마스터 리스트를 오늘 날짜와 함께 로컬 DB 파일에 정렬된 JSON으로 저장하는 메서드
    func saveMasterItems(_ items: [StockSearchItem]) throws {
        var map: [String: StockSearchItem] = [:]
        for item in items {
            map[item.symbol] = item
        }
        self.cachedItemMap = map
        
        let record = StockMasterDBRecord(
            syncDateKST: todayKSTDateString(),
            updatedAt: Date(),
            items: items
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(record)
        try data.write(to: fileURL, options: Data.WritingOptions.atomic)
    }
}
