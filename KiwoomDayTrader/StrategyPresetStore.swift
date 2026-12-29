// [StrategyPresetStore.swift - 블럭 1/6]
// ============================================================================
// 파일명: StrategyPresetStore.swift
// 설명: SwiftData(@Model) 정규화 ERD(StrategyPresetEntity 1:N WatchlistGroupEntity 1:N WatchlistItemEntity N:1 StockMasterEntity) 영구 저장소 모듈
// 변경이력:
// 1. 2026-12-25 20:24, 전략 프리셋 저장·조회 초기 구현
// 2. 2026-12-27 20:48, SwiftData(@Model) 기반 전략 프리셋 영구 저장 전환
// 3. 2026-12-27 20:52, 감시 종목 바스켓(WatchlistItemEntity) 및 시스템 런타임 설정(SystemSettingsEntity) 통합 SwiftData 저장 확장
// 4. 2026-12-27 20:59, 순수 SwiftData 단일 입출력으로 정비
// 5. 2026-12-27 22:34, 코스피·코스닥 전 종목 마스터(StockMasterEntity) 및 동기화 메타(StockMasterSyncMetaEntity)까지 통합 SwiftData 스키마에 편입
// 6. 2026-12-27 22:42, WatchlistItemEntity와 StockMasterEntity 사이에 @Relationship 양방향 외래키(FK) 연결 추가
// 7. 2026-12-28 22:55, 30건 로드맵 1단계: 바스켓 그룹화(WatchlistGroupEntity · SECTOR/CUSTOM 구분 · 고정 바스켓 보호) 및 전담 전략 프리셋 1:1 ERD 정규화 구현
// 8. 2026-12-28 23:45, 고정 바스켓 포함 모든 바스켓 그룹의 이름 및 섹터명 변경 지원(updateBasketGroup) 보강
// 9. 2026-12-29 09:24, 앱 재실행 시 inverse relationship 지연으로 바스켓 종목이 누락되지 않도록 WatchlistItemEntity 테이블 직접 fetch·복합키 매칭 보장
// ============================================================================

import Foundation
import SwiftData

/// 감시 바스켓 분류 구분 열거형 (업종·섹터 바스켓 vs 사용자 정의 바스켓)
nonisolated enum WatchlistBasketType: String, Codable, Sendable, CaseIterable, Identifiable {
    case sector = "SECTOR"
    case custom = "CUSTOM"
    
    /// Identifiable 준수를 위한 고유 식별자 프로퍼티
    var id: String { rawValue }
    
    /// UI 세그먼트 및 배지에 표시할 한글 분류명 프로퍼티
    var displayTitle: String {
        switch self {
        case .sector: return "업종·섹터 바스켓"
        case .custom: return "사용자 정의 바스켓"
        }
    }
}

/// UI 및 ViewModel 전달용 바스켓 그룹 경량 DTO 구조체
nonisolated struct WatchlistBasketGroup: Identifiable, Codable, Sendable, Equatable {
    let id: String
    var name: String
    var basketType: WatchlistBasketType
    var sectorName: String?
    var isSystemProtected: Bool
    var isActive: Bool
    var sortOrder: Int
    var assignedPresetID: UUID?
    var symbols: [String]
}

/// SwiftData 영구 저장소에 저장되는 전략 프리셋 엔티티 모델 (1 : N 바스켓 그룹 연결)
@Model
final class StrategyPresetEntity {
    @Attribute(.unique) var presetIDString: String
    var sortOrder: Int
    var name: String
    var payloadJSON: Data
    var updatedAt: Date
    
    @Relationship(deleteRule: .nullify, inverse: \WatchlistGroupEntity.strategyPreset)
    var basketGroups: [WatchlistGroupEntity]?
    
    /// 전략 프리셋 엔티티를 초기화하는 생성자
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

/// SwiftData 영구 저장소에 저장되는 감시 바스켓 그룹 엔티티 모델 (전담 전략 프리셋 1:1 연결 및 소속 종목 1:N 관리)
@Model
final class WatchlistGroupEntity {
    @Attribute(.unique) var groupID: String
    var name: String
    var basketTypeRaw: String
    var sectorName: String?
    var isSystemProtected: Bool
    var isActive: Bool
    var sortOrder: Int
    var createdAt: Date
    var updatedAt: Date
    
    var strategyPreset: StrategyPresetEntity?
    
    @Relationship(deleteRule: .cascade, inverse: \WatchlistItemEntity.group)
    var items: [WatchlistItemEntity]?
    
    /// 문자열 원시값(basketTypeRaw)과 WatchlistBasketType 열거형을 양방향 변환하는 계산 프로퍼티
    var basketType: WatchlistBasketType {
        get { WatchlistBasketType(rawValue: basketTypeRaw) ?? .custom }
        set { basketTypeRaw = newValue.rawValue }
    }
    
    /// 감시 바스켓 그룹 엔티티를 초기화하는 생성자
    init(
        groupID: String = UUID().uuidString,
        name: String,
        basketType: WatchlistBasketType = .custom,
        sectorName: String? = nil,
        isSystemProtected: Bool = false,
        isActive: Bool = false,
        sortOrder: Int = 0,
        strategyPreset: StrategyPresetEntity? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.groupID = groupID
        self.name = name
        self.basketTypeRaw = basketType.rawValue
        self.sectorName = sectorName
        self.isSystemProtected = isSystemProtected
        self.isActive = isActive
        self.sortOrder = sortOrder
        self.strategyPreset = strategyPreset
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// SwiftData 영구 저장소에 저장되는 감시 종목 바스켓 개별 엔티티 모델 (WatchlistGroupEntity 및 StockMasterEntity와 외래키 관계 연결)
@Model
final class WatchlistItemEntity {
    @Attribute(.unique) var groupSymbolKey: String
    var symbol: String
    var sortOrder: Int
    var addedAt: Date
    
    var group: WatchlistGroupEntity?
    var stockMaster: StockMasterEntity?
    
    /// 바스켓 소속 개별 종목 엔티티를 초기화하는 생성자
    init(
        groupID: String,
        symbol: String,
        sortOrder: Int,
        addedAt: Date = Date(),
        group: WatchlistGroupEntity? = nil,
        stockMaster: StockMasterEntity? = nil
    ) {
        self.groupSymbolKey = groupID + "_" + symbol
        self.symbol = symbol
        self.sortOrder = sortOrder
        self.addedAt = addedAt
        self.group = group
        self.stockMaster = stockMaster
    }
}
// [StrategyPresetStore.swift - 블럭 2/6]
/// SwiftData 영구 저장소에 저장되는 시스템 런타임 환경설정 엔티티 모델
@Model
final class SystemSettingsEntity {
    @Attribute(.unique) var profileKey: String
    var payloadJSON: Data
    var updatedAt: Date
    
    /// 시스템 환경설정 엔티티를 초기화하는 생성자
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
    var watchlistItems: [WatchlistItemEntity]?
    
    /// StockSearchItem DTO로부터 전 종목 마스터 엔티티를 생성하는 초기화 메서드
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
    
    /// SwiftData 엔티티를 검색 및 화면 표시용 불변 DTO(StockSearchItem)로 변환하는 메서드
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
    
    /// 전 종목 마스터 동기화 메타데이터 엔티티를 초기화하는 생성자
    init(metaKey: String = "default", syncDateKST: String, totalCount: Int, updatedAt: Date = Date()) {
        self.metaKey = metaKey
        self.syncDateKST = syncDateKST
        self.totalCount = totalCount
        self.updatedAt = updatedAt
    }
}
// [StrategyPresetStore.swift - 블럭 3/6]
/// 전략 프리셋 · 감시 바스켓 그룹 · 시스템 환경설정 · 전 종목 마스터를 통합 관리하는 SwiftData 영구 저장소
@MainActor
enum AppPersistentSwiftDataStore {
    static let primaryDefaultGroupID = "SYSTEM_DEFAULT_LEADERS_BASKET"
    static let afterMarketDefaultGroupID = "SYSTEM_AFTER_MARKET_BASKET"
    static let inverseHedgeDefaultGroupID = "SYSTEM_INVERSE_HEDGE_BASKET"
    
    /// 앱 전역에서 공유하는 통합 SwiftData ModelContainer (정규화된 V2 스키마)
    static let sharedContainer: ModelContainer = {
        let schema = Schema([
            StrategyPresetEntity.self,
            WatchlistGroupEntity.self,
            WatchlistItemEntity.self,
            SystemSettingsEntity.self,
            StockMasterEntity.self,
            StockMasterSyncMetaEntity.self
        ])
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? FileManager.default.temporaryDirectory
        let dirURL = appSupport.appendingPathComponent("KiwoomDayTrader", isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        let storeURL = dirURL.appendingPathComponent("StrategyPresetsV2.store")
        
        let config = ModelConfiguration("StrategyPresetsV2", schema: schema, url: storeURL)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            let fallback = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            return try! ModelContainer(for: schema, configurations: [fallback])
        }
    }()
    
    /// SwiftData 스토어 파일 경로를 반환하는 정적 계산 프로퍼티
    static var storeFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("KiwoomDayTrader", isDirectory: true)
            .appendingPathComponent("StrategyPresetsV2.store")
    }
    
    // MARK: - 전 종목 마스터 (StockMaster) SwiftData 입출력
    
    /// 로컬 SwiftData에 저장된 전 종목 마스터 전체 리스트와 KST 동기화 기준일을 불러오는 메서드
    static func loadStockMaster() -> (syncDateKST: String, items: [StockSearchItem])? {
        let context = sharedContainer.mainContext
        let metaDescriptor = FetchDescriptor<StockMasterSyncMetaEntity>()
        let itemDescriptor = FetchDescriptor<StockMasterEntity>()
        
        guard let entities = try? context.fetch(itemDescriptor), !entities.isEmpty else {
            return nil
        }
        let metaList = (try? context.fetch(metaDescriptor)) ?? .init()
        let syncDate = metaList.first(where: { $0.metaKey == "default" })?.syncDateKST ?? ""
        let items = entities.map { $0.toStockSearchItem() }
        return (syncDate, items)
    }
    
    /// 키움 서버에서 조회한 전 종목 마스터 데이터를 SwiftData에 Upsert 저장하고 바스켓 외래키를 자동 연결하는 메서드
    static func saveStockMaster(items: [StockSearchItem], syncDateKST: String) throws {
        let context = sharedContainer.mainContext
        
        let existingDescriptor = FetchDescriptor<StockMasterEntity>()
        let existingEntities = (try? context.fetch(existingDescriptor)) ?? .init()
        
        let incomingSymbols = Set(items.map { $0.symbol })
        for entity in existingEntities where !incomingSymbols.contains(entity.symbol) {
            context.delete(entity)
        }
        
        var existingBySymbol: [String: StockMasterEntity] = .init()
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
        let metaEntities = (try? context.fetch(metaDescriptor)) ?? .init()
        if let meta = metaEntities.first(where: { $0.metaKey == "default" }) {
            meta.syncDateKST = syncDateKST
            meta.totalCount = items.count
            meta.updatedAt = Date()
        } else {
            context.insert(StockMasterSyncMetaEntity(syncDateKST: syncDateKST, totalCount: items.count))
        }
        
        try context.save()
    }
    // [StrategyPresetStore.swift - 블럭 4/6]
    // MARK: - 감시 바스켓 그룹화 & 전담 전략 프리셋 1:1 ERD 입출력
    
    /// 시스템 고정 바스켓 3종과 구버전 V1 데이터 이관을 보장하는 초기화 헬퍼 메서드
    private static func ensureNormalizedBasketGroupsInitialized(in context: ModelContext) -> [WatchlistGroupEntity] {
        _ = loadPresets()
        let groupDescriptor = FetchDescriptor<WatchlistGroupEntity>(
            sortBy: [SortDescriptor(\.sortOrder, order: .forward)]
        )
        let existingGroups = (try? context.fetch(groupDescriptor)) ?? .init()
        if !existingGroups.isEmpty {
            return existingGroups
        }
        
        let presetEntities = (try? context.fetch(FetchDescriptor<StrategyPresetEntity>())) ?? .init()
        let defaultPresetEntity = presetEntities.first(where: { $0.presetIDString == "00000000-0000-0000-0000-000000000001" }) ?? presetEntities.first
        let inversePresetEntity = presetEntities.first(where: { $0.presetIDString == StrategyPreset.inverseHedgePresetID.uuidString }) ?? defaultPresetEntity
        
        let legacySymbols = migrateLegacyV1WatchlistIfAvailable() ?? ["005930", "000660", "035420"]
        let masterMap = fetchStockMasterMap(in: context)
        
        let leadersGroup = WatchlistGroupEntity(
            groupID: primaryDefaultGroupID,
            name: "오늘의 주도주 바스켓",
            basketType: .custom,
            sectorName: nil,
            isSystemProtected: true,
            isActive: true,
            sortOrder: 0,
            strategyPreset: defaultPresetEntity
        )
        context.insert(leadersGroup)
        
        for (idx, sym) in legacySymbols.enumerated() {
            let item = WatchlistItemEntity(
                groupID: leadersGroup.groupID,
                symbol: sym,
                sortOrder: idx,
                group: leadersGroup,
                stockMaster: masterMap[sym]
            )
            context.insert(item)
        }
        
        let afterMarketGroup = WatchlistGroupEntity(
            groupID: afterMarketDefaultGroupID,
            name: "애프터마켓 고확률 바스켓",
            basketType: .custom,
            sectorName: nil,
            isSystemProtected: true,
            isActive: false,
            sortOrder: 1,
            strategyPreset: defaultPresetEntity
        )
        context.insert(afterMarketGroup)
        let afterMarketItem = WatchlistItemEntity(
            groupID: afterMarketGroup.groupID,
            symbol: "133690",
            sortOrder: 0,
            group: afterMarketGroup,
            stockMaster: masterMap["133690"]
        )
        context.insert(afterMarketItem)
        
        let inverseGroup = WatchlistGroupEntity(
            groupID: inverseHedgeDefaultGroupID,
            name: "지수 헤지 · 인버스 바스켓",
            basketType: .custom,
            sectorName: "지수·인버스",
            isSystemProtected: true,
            isActive: false,
            sortOrder: 2,
            strategyPreset: inversePresetEntity
        )
        context.insert(inverseGroup)
        let inverseItem = WatchlistItemEntity(
            groupID: inverseGroup.groupID,
            symbol: "114800",
            sortOrder: 0,
            group: inverseGroup,
            stockMaster: masterMap["114800"]
        )
        context.insert(inverseItem)
        
        try? context.save()
        return (try? context.fetch(groupDescriptor)) ?? [leadersGroup, afterMarketGroup, inverseGroup]
    }
    
    /// 구버전 StrategyPresetsV1.store가 디스크에 남아 있는 경우 기존 감시종목 리스트를 안전하게 읽어오는 마이그레이션 헬퍼 메서드
    private static func migrateLegacyV1WatchlistIfAvailable() -> [String]? {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? FileManager.default.temporaryDirectory
        let legacyURL = appSupport
            .appendingPathComponent("KiwoomDayTrader", isDirectory: true)
            .appendingPathComponent("StrategyPresetsV1.store")
        guard FileManager.default.fileExists(atPath: legacyURL.path) else { return nil }
        
        let legacySchema = Schema([
            StrategyPresetEntity.self,
            WatchlistItemEntity.self,
            SystemSettingsEntity.self,
            StockMasterEntity.self,
            StockMasterSyncMetaEntity.self
        ])
        let legacyConfig = ModelConfiguration("StrategyPresetsV1", schema: legacySchema, url: legacyURL)
        guard let legacyContainer = try? ModelContainer(for: legacySchema, configurations: [legacyConfig]) else {
            return nil
        }
        let descriptor = FetchDescriptor<WatchlistItemEntity>(
            sortBy: [SortDescriptor(\.sortOrder, order: .forward)]
        )
        guard let items = try? legacyContainer.mainContext.fetch(descriptor), !items.isEmpty else {
            return nil
        }
        return items.map { $0.symbol }
    }
    // [StrategyPresetStore.swift - 블럭 5/6]
    /// WatchlistItemEntity 테이블을 직접 조회하여 inverse relationship 지연 없이 각 바스켓 소속 종목을 100% 정확히 복원하는 메서드
    static func loadBasketGroups() -> [WatchlistBasketGroup] {
        let context = sharedContainer.mainContext
        let groups = ensureNormalizedBasketGroupsInitialized(in: context)
        let masterMap = fetchStockMasterMap(in: context)
        
        // inverse relationship(group.items) 지연에 영향을 받지 않도록 WatchlistItemEntity 전체를 직접 fetch
        let itemDescriptor = FetchDescriptor<WatchlistItemEntity>(
            sortBy: [SortDescriptor(\.sortOrder, order: .forward)]
        )
        let allItems = (try? context.fetch(itemDescriptor)) ?? .init()
        var needsSave = false
        
        let result: [WatchlistBasketGroup] = groups.map { group in
            let keyPrefix = group.groupID + "_"
            let matchedItems = allItems
                .filter { item in
                    item.group?.groupID == group.groupID || item.groupSymbolKey.hasPrefix(keyPrefix)
                }
                .sorted { $0.sortOrder < $1.sortOrder }
            
            for item in matchedItems {
                if item.group == nil {
                    item.group = group
                    needsSave = true
                }
                if item.stockMaster == nil, let master = masterMap[item.symbol] {
                    item.stockMaster = master
                    needsSave = true
                }
            }
            
            let assignedUUID = group.strategyPreset.flatMap { UUID(uuidString: $0.presetIDString) }
            return WatchlistBasketGroup(
                id: group.groupID,
                name: group.name,
                basketType: group.basketType,
                sectorName: group.sectorName,
                isSystemProtected: group.isSystemProtected,
                isActive: group.isActive,
                sortOrder: group.sortOrder,
                assignedPresetID: assignedUUID,
                symbols: matchedItems.map { $0.symbol }
            )
        }
        
        if needsSave {
            try? context.save()
        }
        return result
    }
    
    /// 새 사용자 정의 바스켓 또는 업종·섹터 바스켓 그룹을 생성하고 전담 전략 프리셋과 1:1 연결하는 메서드
    @discardableResult
    static func createBasketGroup(
        name: String,
        basketType: WatchlistBasketType,
        sectorName: String? = nil,
        assignedPresetID: UUID?,
        initialSymbols: [String] = .init(),
        activateImmediately: Bool = true
    ) -> WatchlistBasketGroup {
        let context = sharedContainer.mainContext
        let existingGroups = ensureNormalizedBasketGroupsInitialized(in: context)
        let nextOrder = (existingGroups.map { $0.sortOrder }.max() ?? -1) + 1
        
        if activateImmediately {
            for g in existingGroups {
                g.isActive = false
            }
        }
        
        let presetEntities = (try? context.fetch(FetchDescriptor<StrategyPresetEntity>())) ?? .init()
        let targetPresetEntity = assignedPresetID.flatMap { pid in
            presetEntities.first(where: { $0.presetIDString == pid.uuidString })
        } ?? presetEntities.first
        
        let newGroup = WatchlistGroupEntity(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            basketType: basketType,
            sectorName: sectorName?.trimmingCharacters(in: .whitespacesAndNewlines),
            isSystemProtected: false,
            isActive: activateImmediately,
            sortOrder: nextOrder,
            strategyPreset: targetPresetEntity
        )
        context.insert(newGroup)
        
        let masterMap = fetchStockMasterMap(in: context)
        let uniqueSymbols = Array(NSOrderedSet(array: initialSymbols)).compactMap { $0 as? String }
        for (idx, sym) in uniqueSymbols.enumerated() {
            let item = WatchlistItemEntity(
                groupID: newGroup.groupID,
                symbol: sym,
                sortOrder: idx,
                group: newGroup,
                stockMaster: masterMap[sym]
            )
            context.insert(item)
        }
        
        try? context.save()
        return WatchlistBasketGroup(
            id: newGroup.groupID,
            name: newGroup.name,
            basketType: newGroup.basketType,
            sectorName: newGroup.sectorName,
            isSystemProtected: newGroup.isSystemProtected,
            isActive: newGroup.isActive,
            sortOrder: newGroup.sortOrder,
            assignedPresetID: targetPresetEntity.flatMap { UUID(uuidString: $0.presetIDString) },
            symbols: uniqueSymbols
        )
    }
    
    /// 특정 바스켓 그룹을 현재 활성 바스켓으로 전환하는 메서드
    static func setActiveBasketGroup(groupID: String) {
        let context = sharedContainer.mainContext
        let groups = ensureNormalizedBasketGroupsInitialized(in: context)
        guard groups.contains(where: { $0.groupID == groupID }) else { return }
        for g in groups {
            g.isActive = (g.groupID == groupID)
            if g.isActive {
                g.updatedAt = Date()
            }
        }
        try? context.save()
    }
    
    /// 특정 바스켓 그룹의 전담 전략 프리셋(1:1) 및 이름·분류·섹터 속성을 업데이트하는 메서드
    static func updateBasketGroup(
        groupID: String,
        name: String? = nil,
        basketType: WatchlistBasketType? = nil,
        sectorName: String? = nil,
        assignedPresetID: UUID?
    ) {
        let context = sharedContainer.mainContext
        let groups = ensureNormalizedBasketGroupsInitialized(in: context)
        guard let target = groups.first(where: { $0.groupID == groupID }) else { return }
        
        if let newName = name, !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            target.name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let newType = basketType {
            target.basketType = newType
        }
        if let newSector = sectorName {
            let trimmedSector = newSector.trimmingCharacters(in: .whitespacesAndNewlines)
            target.sectorName = trimmedSector.isEmpty ? nil : trimmedSector
        } else if basketType == .custom {
            target.sectorName = nil
        }
        
        let presetEntities = (try? context.fetch(FetchDescriptor<StrategyPresetEntity>())) ?? .init()
        if let pid = assignedPresetID {
            target.strategyPreset = presetEntities.first(where: { $0.presetIDString == pid.uuidString })
        } else {
            target.strategyPreset = nil
        }
        target.updatedAt = Date()
        try? context.save()
    }
    
    /// 특정 바스켓 그룹의 소속 종목 리스트를 직접 조회 기반 복합키로 정확히 저장·교체하는 메서드
    static func saveSymbols(_ symbols: [String], inGroup groupID: String) {
        let context = sharedContainer.mainContext
        let groups = ensureNormalizedBasketGroupsInitialized(in: context)
        guard let targetGroup = groups.first(where: { $0.groupID == groupID }) else { return }
        
        let masterMap = fetchStockMasterMap(in: context)
        let keyPrefix = groupID + "_"
        let allItems = (try? context.fetch(FetchDescriptor<WatchlistItemEntity>())) ?? .init()
        let currentItems = allItems.filter {
            $0.group?.groupID == groupID || $0.groupSymbolKey.hasPrefix(keyPrefix)
        }
        let incomingSet = Set(symbols)
        
        for item in currentItems where !incomingSet.contains(item.symbol) {
            context.delete(item)
        }
        
        var existingBySymbol: [String: WatchlistItemEntity] = .init()
        for item in currentItems where incomingSet.contains(item.symbol) {
            existingBySymbol[item.symbol] = item
        }
        
        for (idx, sym) in symbols.enumerated() {
            if let existing = existingBySymbol[sym] {
                existing.sortOrder = idx
                existing.group = targetGroup
                if existing.stockMaster == nil {
                    existing.stockMaster = masterMap[sym]
                }
            } else {
                let inserted = WatchlistItemEntity(
                    groupID: groupID,
                    symbol: sym,
                    sortOrder: idx,
                    group: targetGroup,
                    stockMaster: masterMap[sym]
                )
                context.insert(inserted)
            }
        }
        
        targetGroup.updatedAt = Date()
        try? context.save()
    }
    
    /// 고정 바스켓을 포함한 특정 바스켓의 소속 종목을 모두 비우는(0개 초기화) 메서드
    static func clearAllSymbols(inGroup groupID: String) {
        saveSymbols(.init(), inGroup: groupID)
    }
    
    /// 사용자 정의·섹터 바스켓 그룹을 삭제하는 메서드 (isSystemProtected 고정 바스켓은 삭제 보호)
    @discardableResult
    static func deleteBasketGroup(groupID: String) -> Bool {
        let context = sharedContainer.mainContext
        let groups = ensureNormalizedBasketGroupsInitialized(in: context)
        guard let target = groups.first(where: { $0.groupID == groupID }),
              !target.isSystemProtected else {
            return false
        }
        
        let keyPrefix = groupID + "_"
        let allItems = (try? context.fetch(FetchDescriptor<WatchlistItemEntity>())) ?? .init()
        for item in allItems where item.group?.groupID == groupID || item.groupSymbolKey.hasPrefix(keyPrefix) {
            context.delete(item)
        }
        
        let wasActive = target.isActive
        context.delete(target)
        
        if wasActive, let fallback = groups.first(where: { $0.groupID != groupID }) {
            fallback.isActive = true
        }
        try? context.save()
        return true
    }
    // [StrategyPresetStore.swift - 블럭 6/6]
    // MARK: - 기존 단일 바스켓 호출부 하위 호환 래퍼 (활성 바스켓 자동 연동)
    
    /// 현재 활성화된 바스켓의 종목 리스트를 반환하는 하위 호환 래퍼 메서드
    static func loadWatchlist() -> [String] {
        let groups = loadBasketGroups()
        if let active = groups.first(where: { $0.isActive }) {
            return active.symbols
        }
        if let first = groups.first {
            setActiveBasketGroup(groupID: first.id)
            return first.symbols
        }
        return ["005930", "000660", "035420"]
    }
    
    /// 현재 활성화된 바스켓에 종목 리스트를 저장하는 하위 호환 래퍼 메서드
    static func saveWatchlist(_ symbols: [String]) {
        let groups = loadBasketGroups()
        if let active = groups.first(where: { $0.isActive }) {
            saveSymbols(symbols, inGroup: active.id)
        } else if let first = groups.first {
            saveSymbols(symbols, inGroup: first.id)
        }
    }
    
    /// 전 종목 마스터 엔티티를 종목코드 기준 사전으로 조회하는 내부 헬퍼 메서드
    private static func fetchStockMasterMap(in context: ModelContext) -> [String: StockMasterEntity] {
        let masterDescriptor = FetchDescriptor<StockMasterEntity>()
        let masters = (try? context.fetch(masterDescriptor)) ?? .init()
        var map: [String: StockMasterEntity] = .init()
        for m in masters {
            map[m.symbol] = m
        }
        return map
    }
    
    // MARK: - 시스템 런타임 설정 (SystemRuntimeSettings) SwiftData 입출력
    
    /// SwiftData에 저장된 시스템 런타임 설정 JSON 데이터를 불러오는 메서드
    static func loadSystemSettingsData() -> Data? {
        let context = sharedContainer.mainContext
        let descriptor = FetchDescriptor<SystemSettingsEntity>()
        guard let entities = try? context.fetch(descriptor),
              let record = entities.first(where: { $0.profileKey == "default" }) else {
            return nil
        }
        return record.payloadJSON
    }
    
    /// 시스템 런타임 설정 JSON 데이터를 SwiftData에 저장·갱신하는 메서드
    static func saveSystemSettingsData(_ data: Data) {
        let context = sharedContainer.mainContext
        let descriptor = FetchDescriptor<SystemSettingsEntity>()
        let entities = (try? context.fetch(descriptor)) ?? .init()
        
        if let existing = entities.first(where: { $0.profileKey == "default" }) {
            existing.payloadJSON = data
            existing.updatedAt = Date()
        } else {
            context.insert(SystemSettingsEntity(profileKey: "default", payloadJSON: data))
        }
        
        try? context.save()
    }
    
    /// SwiftData에 저장된 시스템 런타임 설정 데이터를 초기화(삭제)하는 메서드
    static func deleteSystemSettingsData() {
        let context = sharedContainer.mainContext
        let descriptor = FetchDescriptor<SystemSettingsEntity>()
        let entities = (try? context.fetch(descriptor)) ?? .init()
        for entity in entities {
            context.delete(entity)
        }
        try? context.save()
    }
    
    // MARK: - 전략 프리셋 (StrategyPreset) SwiftData 입출력
    
    /// SwiftData에 저장된 전략 프리셋 목록을 불러오고 기본 6종 프리셋과 병합하여 반환하는 메서드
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
    
    /// 전략 프리셋 목록 전체를 정렬 순서와 함께 SwiftData에 동기화 저장하는 메서드
    static func savePresets(_ presets: [StrategyPreset]) {
        let context = sharedContainer.mainContext
        let descriptor = FetchDescriptor<StrategyPresetEntity>()
        let existingEntities = (try? context.fetch(descriptor)) ?? .init()
        
        let incomingIDs = Set(presets.map { $0.id.uuidString })
        for entity in existingEntities where !incomingIDs.contains(entity.presetIDString) {
            context.delete(entity)
        }
        
        var existingByID: [String: StrategyPresetEntity] = .init()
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
    
    /// 저장된 프리셋 목록에 시스템 기본 프리셋 6종이 누락되지 않도록 순서대로 병합하는 헬퍼 메서드
    private static func mergeWithDefaultPresets(_ loaded: [StrategyPreset]) -> [StrategyPreset] {
        var result: [StrategyPreset] = .init()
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
    /// 저장된 전략 프리셋 목록을 불러오는 메서드
    func loadPresets() -> [StrategyPreset] {
        return AppPersistentSwiftDataStore.loadPresets()
    }
    
    /// 전략 프리셋 목록을 영구 저장소에 기록하는 메서드
    func savePresets(_ presets: [StrategyPreset]) {
        AppPersistentSwiftDataStore.savePresets(presets)
    }
}
