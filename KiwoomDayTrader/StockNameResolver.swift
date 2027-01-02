// [StockNameResolver.swift - 블럭 1/3]
// ============================================================================
// 파일명: StockNameResolver.swift
// 설명: 전체 메타데이터·시가총액·시장 내 시가총액 순위 기반 전 종목 검색, 로컬 DB 우선 조회, 위험·스팩 차단 및 공식 시고저 스냅샷 리졸버 모듈
// 변경이력:
// 1. 2026-12-25 23:42, 전체 메타데이터·시가총액·시장 내 시가총액 순위 기반 전 종목 검색 및 로컬 DB 동기화
// 2. 2026-12-26 18:45, 자동매매 신규 진입 차단 대상(관리·투자위험·스팩) 판별 메서드(autoTradeBlockReason) 추가
// 3. 2026-12-27 00:02, 시뮬레이션 모드 중에도 API 키와 listClient가 연결되어 있으면 DB 갱신(ka10099) REST 호출 허용
// 4. 2026-12-29 01:28, 앱 부팅 시 수초간 UI 프리징 방지를 위해 첫 화면 렌더링 이후 지연 적재(0.35초) 및 일괄 딕셔너리 대입 최적화 적용
// 5. 2026-12-29 21:42, 키움 주식기본정보요청(ka10001) 공식 일간 시가·고가·저가·기준가 스냅샷 조회 추가
// 6. 2026-12-31 23:25, 로컬 DB 우선 조회 보장, 구버전 A 접두사 치환 제거 및 병렬·건별 스트리밍 스냅샷 조회(streamOfficialQuoteSnapshots) 추가
// 7. 2027-01-01 18:18, 종목별 API 응답의 부분 업데이트를 받은 즉시 상위 화면 계층으로 전달
// 8. 2027-01-02 19:14, Copilot, 디스크를 사용하지 않는 합성 테스트를 위해 초기 로컬 종목 적재를 선택 가능하게 변경
// ============================================================================

import Foundation
import Combine
import AppKit

/// 종목코드 <-> 한글 종목명 양방향 조회, 전 종목 메타데이터 DB 동기화 및 검색 관리 클래스
@MainActor
final class StockNameResolver: ObservableObject {
    @Published private(set) var symbolToItemMap: [String: StockSearchItem] = .init()
    @Published private(set) var lastMasterSyncDate: String?
    @Published private(set) var isSyncingCatalog: Bool = false
    
    /// 하위 호환용 종목코드 -> 종목명 사전 프로퍼티
    var symbolToNameMap: [String: String] {
        symbolToItemMap.mapValues { $0.name }
    }
    
    private let stockInfoClient: StockInfoQueryingProtocol?
    private let stockListClient: KiwoomStockListClient?
    private let isSimulationMode: Bool
    private lazy var localDB = LocalStockMasterDatabase.shared
    private var hasLoadedLocalCatalog: Bool = false
    
    init(
        stockInfoClient: StockInfoQueryingProtocol? = nil,
        stockListClient: KiwoomStockListClient? = nil,
        isSimulationMode: Bool = false,
        loadLocalCatalogOnInit: Bool = true
    ) {
        self.stockInfoClient = stockInfoClient
        self.stockListClient = stockListClient
        self.isSimulationMode = isSimulationMode
        
        var initialMap: [String: StockSearchItem] = .init()
        initialMap.reserveCapacity(Self.extendedDefaultStocks.count)
        for (code, name) in Self.extendedDefaultStocks {
            initialMap[code] = StockSearchItem(symbol: code, name: name, marketType: "KRX")
        }
        self.symbolToItemMap = initialMap
        
        if loadLocalCatalogOnInit {
            Task { [weak self] in
                // 앱 첫 화면 프레임이 즉시 렌더링되도록 0.35초 양보 후 전 종목 마스터 적재
                try? await Task.sleep(nanoseconds: 350_000_000)
                await self?.loadFromLocalDatabase(forceReload: false)
            }
        }
    }
    
    /// 특정 종목코드의 전체 메타데이터(시가총액, 순위, NXT여부, 상태 등)를 반환하는 메서드
    func metadata(for symbol: String) -> StockSearchItem? {
        return symbolToItemMap[symbol]
    }
    
    /// 해당 종목이 관리·투자위험·경고·주의·스팩(SPAC)·정리매매 등 자동매매 차단 대상이면 차단 사유를 반환하는 메서드
    func autoTradeBlockReason(for symbol: String) -> String? {
        return symbolToItemMap[symbol]?.autoTradeBlockReason
    }
    
    /// 로컬 전 종목 DB 파일 위치를 Finder 창에서 바로 열어 보여주는 메서드
    func revealDatabaseInFinder() {
        Task {
            let fileURL = await localDB.databaseFileURL()
            if FileManager.default.fileExists(atPath: fileURL.path) {
                NSWorkspace.shared.activateFileViewerSelecting([fileURL])
            } else {
                NSWorkspace.shared.open(fileURL.deletingLastPathComponent())
            }
        }
    }
    
    /// 로컬 DB 파일에서 기존에 저장된 전 종목 마스터를 메모리 사전에 일괄 적재하는 메서드
    func loadFromLocalDatabase(forceReload: Bool = true) async {
        if !forceReload && hasLoadedLocalCatalog {
            return
        }
        guard let record = await localDB.loadRecord() else { return }
        applyItemsToMemory(record.items)
        self.lastMasterSyncDate = record.syncDateKST
        self.hasLoadedLocalCatalog = true
    }
    // [StockNameResolver.swift - 블럭 2/3]
    /// 당일(KST) 최초 실행 또는 수동 강제 갱신(force: true) 시 키움 서버(ka10099)에서 전 종목 메타데이터를 받아 로컬 DB에 저장하는 메서드
    func syncFullMarketCatalog(force: Bool = false) async {
        await loadFromLocalDatabase(forceReload: false)
        
        guard let listClient = stockListClient, !isSyncingCatalog else { return }
        
        if !force, await localDB.isSyncedToday() {
            return
        }
        
        isSyncingCatalog = true
        defer { isSyncingCatalog = false }
        
        guard let fetchedItems = try? await listClient.fetchAllListedStocks(), !fetchedItems.isEmpty else {
            return
        }
        
        applyItemsToMemory(fetchedItems)
        try? await localDB.saveMasterItems(fetchedItems)
        self.lastMasterSyncDate = await localDB.todayKSTDateString()
        self.hasLoadedLocalCatalog = true
    }
    
    /// 이미 확보된 종목코드-종목명 사전을 메모리 맵에 일괄 병합하는 메서드
    func registerKnownNames(_ mapping: [String: String]) {
        var nextMap = symbolToItemMap
        var didChange = false
        for (symbol, name) in mapping {
            let cleanSymbol = symbol.trimmingCharacters(in: .whitespaces)
            let cleanName = name.trimmingCharacters(in: .whitespaces)
            guard !cleanSymbol.isEmpty, !cleanName.isEmpty else { continue }
            
            if let existing = nextMap[cleanSymbol] {
                if existing.name != cleanName {
                    nextMap[cleanSymbol] = StockSearchItem(
                        symbol: cleanSymbol,
                        name: cleanName,
                        marketType: existing.marketType,
                        marketCode: existing.marketCode,
                        marketName: existing.marketName,
                        lastPrice: existing.lastPrice,
                        listCount: existing.listCount,
                        marketCap: existing.marketCap,
                        marketCapRank: existing.marketCapRank,
                        upName: existing.upName,
                        upSizeName: existing.upSizeName,
                        companyClassName: existing.companyClassName,
                        regDay: existing.regDay,
                        state: existing.state,
                        orderWarning: existing.orderWarning,
                        auditInfo: existing.auditInfo,
                        nxtEnable: existing.nxtEnable
                    )
                    didChange = true
                }
            } else {
                nextMap[cleanSymbol] = StockSearchItem(symbol: cleanSymbol, name: cleanName, marketType: "KRX")
                didChange = true
            }
        }
        if didChange {
            symbolToItemMap = nextMap
        }
    }
    
    /// 종목코드에 해당하는 한글 종목명을 반환하며 미등록 시 코드 자체를 반환하는 메서드
    func displayName(for symbol: String) -> String {
        return symbolToItemMap[symbol]?.name ?? symbol
    }
    
    /// "삼성전자 (005930)" 형식으로 표시할 통합 타이틀을 반환하는 메서드
    func formattedTitle(for symbol: String) -> String {
        if let item = symbolToItemMap[symbol], item.name != symbol {
            return item.name + " (" + symbol + ")"
        }
        return symbol
    }
    
    /// 검색어(종목명 부분 일치 또는 종목코드 앞자리 일치)로 후보 종목 리스트를 시가총액 순위·일치도 순으로 반환하는 메서드
    func searchStocks(query: String, excluding: Set<String> = .init()) -> [StockSearchItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .init() }
        let normalizedQuery = trimmed.replacingOccurrences(of: " ", with: "").lowercased()
        
        let matches = symbolToItemMap.values.filter { item in
            guard !excluding.contains(item.symbol) else { return false }
            let normalizedName = item.name.replacingOccurrences(of: " ", with: "").lowercased()
            return normalizedName.contains(normalizedQuery) || item.symbol.hasPrefix(normalizedQuery)
        }
        
        return matches.sorted { lhs, rhs in
            let lExact = lhs.name.lowercased() == normalizedQuery || lhs.symbol == normalizedQuery
            let rExact = rhs.name.lowercased() == normalizedQuery || rhs.symbol == normalizedQuery
            if lExact != rExact { return lExact }
            
            let lPrefix = lhs.name.lowercased().hasPrefix(normalizedQuery) || lhs.symbol.hasPrefix(normalizedQuery)
            let rPrefix = rhs.name.lowercased().hasPrefix(normalizedQuery) || rhs.symbol.hasPrefix(normalizedQuery)
            if lPrefix != rPrefix { return lPrefix }
            
            if lhs.marketCap != rhs.marketCap {
                return lhs.marketCap > rhs.marketCap
            }
            return lhs.name < rhs.name
        }
    }
    // [StockNameResolver.swift - 블럭 3/3]
    /// 로컬 전 종목 DB를 최우선 적재·조회한 뒤, DB에도 없는 신규 상장 종목만 예외적으로 API 조회하는 메서드
    func resolveSymbols(_ symbols: [String]) async {
        await loadFromLocalDatabase(forceReload: false)
        guard let client = stockInfoClient else { return }
        for symbol in symbols {
            if let existing = symbolToItemMap[symbol], existing.name != symbol {
                continue
            }
            if let fetchedName = try? await client.fetchStockName(symbol: symbol), !fetchedName.isEmpty {
                registerKnownNames([symbol: fetchedName])
            }
        }
    }
    
    /// 지정된 종목 목록을 병렬 조회하고 각 공식 API 응답의 부분 업데이트를 즉시 전달하는 메서드
    func streamOfficialQuoteUpdates(
        for symbols: [String],
        onUpdate: @escaping @MainActor @Sendable (OfficialStockQuoteUpdate) -> Void
    ) async -> [String: OfficialStockQuoteSnapshot] {
        await loadFromLocalDatabase(forceReload: false)
        guard let client = stockInfoClient else { return .init() }
        
        let cleanSymbols = symbols.map {
            $0.replacingOccurrences(of: "_NX", with: "")
                .replacingOccurrences(of: "_AL", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        
        var result: [String: OfficialStockQuoteSnapshot] = .init()
        var discoveredNames: [String: String] = .init()
        
        await withTaskGroup(of: (String, OfficialStockQuoteSnapshot?).self) { group in
            for sym in cleanSymbols {
                group.addTask {
                    let snap = try? await client.fetchOfficialQuoteSnapshot(
                        symbol: sym,
                        onUpdate: onUpdate
                    )
                    return (sym, snap)
                }
            }
            for await (sym, snap) in group {
                guard let snapshot = snap else { continue }
                result[sym] = snapshot
                if !snapshot.stockName.isEmpty {
                    discoveredNames[sym] = snapshot.stockName
                }
            }
        }
        
        if !discoveredNames.isEmpty {
            registerKnownNames(discoveredNames)
        }
        return result
    }
    
    /// 2,800여 건의 전 종목 메타데이터를 로컬 딕셔너리에 먼저 조립한 뒤 단 1회만 @Published 프로퍼티에 대입하여 UI 갱신 폭주를 차단하는 헬퍼
    private func applyItemsToMemory(_ items: [StockSearchItem]) {
        var nextMap = symbolToItemMap
        nextMap.reserveCapacity(max(nextMap.count, items.count))
        for item in items {
            let cleanSymbol = item.symbol.trimmingCharacters(in: .whitespaces)
            guard !cleanSymbol.isEmpty, !item.name.isEmpty else { continue }
            nextMap[cleanSymbol] = item
        }
        symbolToItemMap = nextMap
    }
    
    private static let extendedDefaultStocks: [String: String] = [
        "005930": "삼성전자", "005935": "삼성전자우", "000660": "SK하이닉스", "373220": "LG에너지솔루션",
        "207940": "삼성바이오로직스", "005380": "현대차", "000270": "기아", "068270": "셀트리온",
        "005490": "POSCO홀딩스", "035420": "NAVER", "035720": "카카오", "051910": "LG화학",
        "006400": "삼성SDI", "105560": "KB금융", "055550": "신한지주", "086790": "하나금융지주",
        "316140": "우리금융지주", "028260": "삼성물산", "012330": "현대모비스", "066570": "LG전자",
        "003550": "LG", "034730": "SK", "096770": "SK이노베이션", "017670": "SK텔레콤",
        "030200": "KT", "032640": "LG유플러스", "015760": "한국전력", "034020": "두산에너빌리티",
        "042660": "한화오션", "012450": "한화에어로스페이스", "009540": "HD한국조선해양", "329180": "HD현대중공업",
        "267260": "HD현대일렉트릭", "010120": "LS ELECTRIC", "006260": "LS", "003670": "포스코퓨처엠",
        "247540": "에코프로비엠", "086520": "에코프로", "196170": "알테오젠", "028300": "HLB",
        "000100": "유한양행", "128940": "한미약품", "326030": "SK바이오팜", "042700": "한미반도체",
        "058470": "리노공업", "403870": "HPSP", "039030": "이오테크닉스", "000990": "DB하이텍",
        "005070": "코스모신소재", "066970": "엘앤에프", "277810": "레인보우로보틱스", "454910": "두산로보틱스",
        "259960": "크래프톤", "036570": "엔씨소프트", "251270": "넷마블", "293490": "카카오게임즈",
        "352820": "하이브", "041510": "에스엠", "035900": "JYP Ent.", "122870": "와이지엔터테인먼트",
        "003490": "대한항공", "011200": "HMM", "010130": "고려아연", "004020": "현대제철",
        "090430": "아모레퍼시픽", "051900": "LG생활건강", "097950": "CJ제일제당", "000120": "CJ대한통운",
        "032830": "삼성생명", "000810": "삼성화재", "006800": "미래에셋증권", "005940": "NH투자증권",
        "039490": "키움증권", "071050": "한국금융지주", "016360": "삼성증권", "377300": "카카오페이",
        "323410": "카카오뱅크", "272210": "한화시스템", "079550": "LIG넥스원", "064350": "현대로템"
    ]
}
