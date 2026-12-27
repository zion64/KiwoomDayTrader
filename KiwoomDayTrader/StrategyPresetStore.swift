// [블럭 1/3]
// ============================================================================
// 파일명: StrategyPresetStore.swift
// 설명: SwiftData(@Model) 영구 저장소(StrategyPresetsV1.store)로 전략 프리셋·감시 바스켓·시스템 설정·전 종목 마스터 및 FK 관계를 관리하는 모듈
// 변경이력:
// 1. 2026-12-25 20:24, 전략 프리셋 저장·조회 초기 구현
// 2. 2026-12-27 20:48, SwiftData(@Model) 기반 전략 프리셋 영구 저장 전환
// 3. 2026-12-27 20:52, 감시 종목 바스켓(WatchlistItemEntity) 및 시스템 런타임 설정(SystemSettingsEntity) 통합 SwiftData 저장 확장
// 4. 2026-12-27 20:59, 순수 SwiftData 단일 입출력으로 정비
// 5. 2026-12-27 22:34, 코스피·코스닥 전 종목 마스터(StockMasterEntity) 및 동기화 메타(StockMasterSyncMetaEntity)까지 통합 SwiftData 스키마에 편입
// 6. 2026-12-27 22:42, WatchlistItemEntity와 StockMasterEntity 사이에 @Relationship 양방향 외래키(FK) 연결 추가
// ============================================================================

import Foundation
import SwiftData

/// SwiftData 영구 저장소에 저장되는 전략 프리셋 엔티티 모델
@Model
final class StrategyPresetEntity {
    @Attribute(.unique) var presetIDString: String
    var sortOrder: Int
    var name: String
    var payloadJSON: Data
    var updatedAt: Date
    
    init(
        presetIDString: String,
        sortOrder: Int,
        name: String,
        payloadJSON: Data,
        updatedAt: Date = Date()
    ) {
        self.presetIDString = presetIDString
        self.sortOrder = sortOrder
        self.name = name
        self.payloadJSON = payloadJSON
        self.updatedAt = updatedAt
    }
}

/// SwiftData 영구 저장소에 저장되는 감시 종목 바스켓 엔티티 모델 (StockMasterEntity와 외래키 관계 연결)
@Model
final class WatchlistItemEntity {
    @Attribute(.unique) var symbol: String
    var sortOrder: Int
    var addedAt: Date
    var stockMaster: StockMasterEntity?
    
    init(
        symbol: String,
        sortOrder: Int,
        addedAt: Date = Date(),
        stockMaster: StockMasterEntity? = nil
    ) {
        self.symbol = symbol
        self.sortOrder = sortOrder
        self.addedAt = addedAt
        self.stockMaster = stockMaster
    }
}

/// SwiftData 영구 저장소에 저장되는 시스템 런타임 환경설정 엔티티 모델
@Model
final class SystemSettingsEntity {
    @Attribute(.unique) var profileKey: String
    var payloadJSON: Data
    var updatedAt: Date
    
    init(profileKey: String = "default", payloadJSON: Data, updatedAt: Date = Date()) {
        self.profileKey = profileKey
        self.payloadJSON = payloadJSON
        self.updatedAt = updatedAt
    }
}

/// SwiftData 영구 저장소에 저장되는 코스피·코스닥 전 종목 마스터 개별 종목 엔티티 모델
@Model
final class StockMasterEntity {
    @Attribute(.unique) var symbol: String
    var name: String
    var marketType: String
    var marketCode: String
    var marketName: String
    var lastPrice: Int
    var listCount: Int
    var marketCap: Int
    var marketCapRank: Int
    var upName: String
    var upSizeName: String
    var companyClassName: String
    var regDay: String
    var state: String
    var orderWarning: String
    var auditInfo: String
    var nxtEnable: String
    
    @Relationship(deleteRule: .nullify, inverse: \WatchlistItemEntity.stockMaster)
    var watchlistItem: WatchlistItemEntity?
    
    init(from item: StockSearchItem) {
        self.symbol = item.symbol
        self.name = item.name
        self.marketType = item.marketType
        self.marketCode = item.marketCode
        self.marketName = item.marketName
        self.lastPrice = item.lastPrice
        self.listCount = item.listCount
        self.marketCap = item.marketCap
        self.marketCapRank = item.marketCapRank
        self.upName = item.upName
        self.upSizeName = item.upSizeName
        self.companyClassName = item.companyClassName
        self.regDay = item.regDay
        self.state = item.state
        self.orderWarning = item.orderWarning
        self.auditInfo = item.auditInfo
        self.nxtEnable = item.nxtEnable
    }
    
    func toStockSearchItem() -> StockSearchItem {
        return StockSearchItem(
            symbol: symbol,
            name: name,
            marketType: marketType,
            marketCode: marketCode,
            marketName: marketName,
            lastPrice: lastPrice,
            listCount: listCount,
            marketCap: marketCap,
            marketCapRank: marketCapRank,
            upName: upName,
            upSizeName: upSizeName,
            companyClassName: companyClassName,
            regDay: regDay,
            state: state,
            orderWarning: orderWarning,
            auditInfo: auditInfo,
            nxtEnable: nxtEnable
        )
    }
}

/// SwiftData 영구 저장소에 저장되는 전 종목 마스터 동기화 상태 메타데이터 모델
@Model
final class StockMasterSyncMetaEntity {
    @Attribute(.unique) var metaKey: String
    var syncDateKST: String
    var totalCount: Int
    var updatedAt: Date
    
    init(metaKey: String = "default", syncDateKST: String, totalCount: Int, updatedAt: Date = Date()) {
        self.metaKey = metaKey
        self.syncDateKST = syncDateKST
        self.totalCount = totalCount
        self.updatedAt = updatedAt
    }
}
// [블럭 2/3]
/// 전략 프리셋 · 감시 종목 바스켓 · 시스템 환경설정 · 전 종목 마스터를 통합 관리하는 SwiftData 영구 저장소
@MainActor
enum AppPersistentSwiftDataStore {
    /// 앱 전역에서 공유하는 통합 SwiftData ModelContainer
    static let sharedContainer: ModelContainer = {
        let schema = Schema([
            StrategyPresetEntity.self,
            WatchlistItemEntity.self,
            SystemSettingsEntity.self,
            StockMasterEntity.self,
            StockMasterSyncMetaEntity.self
        ])
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dirURL = appSupport.appendingPathComponent("KiwoomDayTrader", isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        let storeURL = dirURL.appendingPathComponent("StrategyPresetsV1.store")
        
        let config = ModelConfiguration("StrategyPresetsV1", schema: schema, url: storeURL)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            let fallback = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            return try! ModelContainer(for: schema, configurations: [fallback])
        }
    }()
    
    /// SwiftData 스토어 파일 경로를 반환하는 헬퍼 프로퍼티
    static var storeFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("KiwoomDayTrader", isDirectory: true)
            .appendingPathComponent("StrategyPresetsV1.store")
    }
    
    // MARK: - 전 종목 마스터 (StockMaster) SwiftData 입출력
    
    static func loadStockMaster() -> (syncDateKST: String, items: [StockSearchItem])? {
        let context = sharedContainer.mainContext
        let metaDescriptor = FetchDescriptor<StockMasterSyncMetaEntity>()
        let itemDescriptor = FetchDescriptor<StockMasterEntity>()
        
        guard let entities = try? context.fetch(itemDescriptor), !entities.isEmpty else {
            return nil
        }
        let metaList = (try? context.fetch(metaDescriptor)) ?? []
        let syncDate = metaList.first(where: { $0.metaKey == "default" })?.syncDateKST ?? ""
        let items = entities.map { $0.toStockSearchItem() }
        return (syncDate, items)
    }
    
    static func saveStockMaster(items: [StockSearchItem], syncDateKST: String) throws {
        let context = sharedContainer.mainContext
        
        let existingDescriptor = FetchDescriptor<StockMasterEntity>()
        let existingEntities = (try? context.fetch(existingDescriptor)) ?? []
        
        let incomingSymbols = Set(items.map { $0.symbol })
        for entity in existingEntities where !incomingSymbols.contains(entity.symbol) {
            context.delete(entity)
        }
        
        var existingBySymbol: [String: StockMasterEntity] = [:]
        for entity in existingEntities where incomingSymbols.contains(entity.symbol) {
            existingBySymbol[entity.symbol] = entity
        }
        
        for item in items {
            if let target = existingBySymbol[item.symbol] {
                target.name = item.name
                target.marketType = item.marketType
                target.marketCode = item.marketCode
                target.marketName = item.marketName
                target.lastPrice = item.lastPrice
                target.listCount = item.listCount
                target.marketCap = item.marketCap
                target.marketCapRank = item.marketCapRank
                target.upName = item.upName
                target.upSizeName = item.upSizeName
                target.companyClassName = item.companyClassName
                target.regDay = item.regDay
                target.state = item.state
                target.orderWarning = item.orderWarning
                target.auditInfo = item.auditInfo
                target.nxtEnable = item.nxtEnable
            } else {
                let inserted = StockMasterEntity(from: item)
                context.insert(inserted)
                existingBySymbol[item.symbol] = inserted
            }
        }
        
        // 전 종목 마스터 갱신 시 기존 감시 바스켓 항목들의 StockMasterEntity 외래키(FK) 자동 재연결
        let watchlistDescriptor = FetchDescriptor<WatchlistItemEntity>()
        if let watchItems = try? context.fetch(watchlistDescriptor) {
            for wItem in watchItems where wItem.stockMaster == nil {
                wItem.stockMaster = existingBySymbol[wItem.symbol]
            }
        }
        
        let metaDescriptor = FetchDescriptor<StockMasterSyncMetaEntity>()
        let metaEntities = (try? context.fetch(metaDescriptor)) ?? []
        if let meta = metaEntities.first(where: { $0.metaKey == "default" }) {
            meta.syncDateKST = syncDateKST
            meta.totalCount = items.count
            meta.updatedAt = Date()
        } else {
            context.insert(StockMasterSyncMetaEntity(syncDateKST: syncDateKST, totalCount: items.count))
        }
        
        try context.save()
    }
    
    // MARK: - 감시 종목 바스켓 (Watchlist) SwiftData 입출력 (StockMasterEntity FK 자동 연결)
    
    static func loadWatchlist() -> [String] {
        let context = sharedContainer.mainContext
        let descriptor = FetchDescriptor<WatchlistItemEntity>(
            sortBy: [SortDescriptor(\.sortOrder, order: .forward)]
        )
        
        if let entities = try? context.fetch(descriptor), !entities.isEmpty {
            let unlinked = entities.filter { $0.stockMaster == nil }
            if !unlinked.isEmpty {
                let masterMap = fetchStockMasterMap(in: context)
                for item in unlinked {
                    item.stockMaster = masterMap[item.symbol]
                }
                try? context.save()
            }
            return entities.map { $0.symbol }
        }
        
        let defaultWatchlist = ["005930", "000660", "035420"]
        saveWatchlist(defaultWatchlist)
        return defaultWatchlist
    }
    
    static func saveWatchlist(_ symbols: [String]) {
        let context = sharedContainer.mainContext
        let descriptor = FetchDescriptor<WatchlistItemEntity>()
        let existingEntities = (try? context.fetch(descriptor)) ?? []
        let masterMap = fetchStockMasterMap(in: context)
        
        let incomingSet = Set(symbols)
        for entity in existingEntities where !incomingSet.contains(entity.symbol) {
            context.delete(entity)
        }
        
        var existingBySymbol: [String: WatchlistItemEntity] = [:]
        for entity in existingEntities where incomingSet.contains(entity.symbol) {
            existingBySymbol[entity.symbol] = entity
        }
        
        for (index, symbol) in symbols.enumerated() {
            let linkedMaster = masterMap[symbol]
            if let target = existingBySymbol[symbol] {
                target.sortOrder = index
                if target.stockMaster == nil {
                    target.stockMaster = linkedMaster
                }
            } else {
                context.insert(
                    WatchlistItemEntity(
                        symbol: symbol,
                        sortOrder: index,
                        stockMaster: linkedMaster
                    )
                )
            }
        }
        
        try? context.save()
    }
    
    private static func fetchStockMasterMap(in context: ModelContext) -> [String: StockMasterEntity] {
        let masterDescriptor = FetchDescriptor<StockMasterEntity>()
        let masters = (try? context.fetch(masterDescriptor)) ?? []
        var map: [String: StockMasterEntity] = [:]
        for m in masters {
            map[m.symbol] = m
        }
        return map
    }
    // [블럭 3/3]
        // MARK: - 시스템 런타임 설정 (SystemRuntimeSettings) SwiftData 입출력
        
        static func loadSystemSettingsData() -> Data? {
            let context = sharedContainer.mainContext
            let descriptor = FetchDescriptor<SystemSettingsEntity>()
            guard let entities = try? context.fetch(descriptor),
                  let record = entities.first(where: { $0.profileKey == "default" }) else {
                return nil
            }
            return record.payloadJSON
        }
        
        static func saveSystemSettingsData(_ data: Data) {
            let context = sharedContainer.mainContext
            let descriptor = FetchDescriptor<SystemSettingsEntity>()
            let entities = (try? context.fetch(descriptor)) ?? []
            
            if let existing = entities.first(where: { $0.profileKey == "default" }) {
                existing.payloadJSON = data
                existing.updatedAt = Date()
            } else {
                context.insert(SystemSettingsEntity(profileKey: "default", payloadJSON: data))
            }
            
            try? context.save()
        }
        
        static func deleteSystemSettingsData() {
            let context = sharedContainer.mainContext
            let descriptor = FetchDescriptor<SystemSettingsEntity>()
            let entities = (try? context.fetch(descriptor)) ?? []
            for entity in entities {
                context.delete(entity)
            }
            try? context.save()
        }
        
        // MARK: - 전략 프리셋 (StrategyPreset) SwiftData 입출력
        
        static func loadPresets() -> [StrategyPreset] {
            let context = sharedContainer.mainContext
            let descriptor = FetchDescriptor<StrategyPresetEntity>(
                sortBy: [SortDescriptor(\.sortOrder, order: .forward)]
            )
            
            if let entities = try? context.fetch(descriptor), !entities.isEmpty {
                let decoder = JSONDecoder()
                let decodedPresets = entities.compactMap { entity -> StrategyPreset? in
                    try? decoder.decode(StrategyPreset.self, from: entity.payloadJSON)
                }
                if !decodedPresets.isEmpty {
                    let merged = mergeWithDefaultPresets(decodedPresets)
                    if merged.count != decodedPresets.count {
                        savePresets(merged)
                    }
                    return merged
                }
            }
            
            let defaults = StrategyPreset.defaultPresets
            savePresets(defaults)
            return defaults
        }
        
        static func savePresets(_ presets: [StrategyPreset]) {
            let context = sharedContainer.mainContext
            let descriptor = FetchDescriptor<StrategyPresetEntity>()
            let existingEntities = (try? context.fetch(descriptor)) ?? []
            
            let incomingIDs = Set(presets.map { $0.id.uuidString })
            for entity in existingEntities where !incomingIDs.contains(entity.presetIDString) {
                context.delete(entity)
            }
            
            var existingByID: [String: StrategyPresetEntity] = [:]
            for entity in existingEntities where incomingIDs.contains(entity.presetIDString) {
                existingByID[entity.presetIDString] = entity
            }
            
            let encoder = JSONEncoder()
            for (index, preset) in presets.enumerated() {
                guard let jsonData = try? encoder.encode(preset) else { continue }
                let idStr = preset.id.uuidString
                if let target = existingByID[idStr] {
                    target.sortOrder = index
                    target.name = preset.name
                    target.payloadJSON = jsonData
                    target.updatedAt = Date()
                } else {
                    let newEntity = StrategyPresetEntity(
                        presetIDString: idStr,
                        sortOrder: index,
                        name: preset.name,
                        payloadJSON: jsonData
                    )
                    context.insert(newEntity)
                }
            }
            
            try? context.save()
        }
        
        private static func mergeWithDefaultPresets(_ loaded: [StrategyPreset]) -> [StrategyPreset] {
            var result: [StrategyPreset] = []
            let loadedMap = Dictionary(uniqueKeysWithValues: loaded.map { ($0.id, $0) })
            
            for def in StrategyPreset.defaultPresets {
                result.append(loadedMap[def.id] ?? def)
            }
            
            let defaultIDs = Set(StrategyPreset.defaultPresets.map { $0.id })
            for item in loaded where !defaultIDs.contains(item.id) {
                result.append(item)
            }
            return result
        }
    }

    /// 기존 호출부와 100% 호환되는 전략 프리셋 저장소 래퍼 구조체
    @MainActor
    struct StrategyPresetStore {
        func loadPresets() -> [StrategyPreset] {
            return AppPersistentSwiftDataStore.loadPresets()
        }
        
        func savePresets(_ presets: [StrategyPreset]) {
            AppPersistentSwiftDataStore.savePresets(presets)
        }
    }
