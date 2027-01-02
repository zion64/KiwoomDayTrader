// [SystemRuntimeSettings.swift - 블럭 1/5]
// ============================================================================
// 파일명: SystemRuntimeSettings.swift
// 설명: 대상 거래소, NXT 프리·애프터마켓 참여 옵션, 마감 전 자동청산 시각, 디버깅 모드, 차등 거래비용 및 SwiftData 영구 저장소 연동 모듈
// 변경이력:
// 1. 2026-12-26 00:48, 대상 거래소(KRX/NXT/SOR), NXT 프리마켓 허용 옵션 및 공식 API 엔드포인트 설정
// 2. 2026-12-26 21:58, 시스템 설정 내 API 호출기록 로깅 토글(enableApiCallLogging) 옵션 추가
// 3. 2026-12-27 12:25, 한국천문연구원 특일 정보 OpenAPI 엔드포인트 URL 및 인증키 설정 필드 추가
// 4. 2026-12-27 12:52, 천문연구원 인증키를 macOS Keychain(KeychainCredentialStore)과 자동 동기화해 재빌드 후에도 영구 보존
// 5. 2026-12-27 13:10, 천문연구원 특일 API 요청변수 solYear(kasiHolidayTargetYear, 디폴트 현재 연도) 설정 필드 추가
// 6. 2026-12-27 15:30, NXT 애프터마켓 허용·자동청산 옵션 및 KRX·NXT(메이커/테이커) 별도 왕복 거래비용률 필드 추가
// 7. 2026-12-27 20:52, 클린 빌드·재빌드 후에도 시스템 환경설정이 보존되도록 SwiftData(AppPersistentSwiftDataStore) 영구 저장 및 스레드 안전 캐시 연동
// 8. 2026-12-29 18:46, 거래소 개장·마감 시각은 키움 WebSocket 0s(장운영구분) 실시간 스트림으로 단일화하고 사용자 설정은 청산 정책만 유지하도록 정비
// 9. 2026-12-31 09:30, 상단 헤더바 디버깅 온/오프 스위치 연동을 위한 enableDebugMode 필드 및 setDebugModeEnabled(_:) 헬퍼 추가
// 10. 2026-12-31 17:20, REST 엔드포인트를 KiwoomEndpoints.json 기반 동적 1:N 레코드(KiwoomEndpointStore)로 이관하고 기본값 복원 시 함께 초기화 연동
// 11. 2027-01-01 16:32, 모의·실전 REST 초당 호출 제한 설정 및 구버전 설정 기본값 호환 추가
// 12. 2027-01-02 12:42, Copilot, 일반 진단 로그 최소 수준 저장과 구버전 기본값 추가
// ============================================================================

import Foundation

/// 앱 전역 시스템 런타임 환경설정 모델 구조체
nonisolated struct SystemRuntimeSettings: Codable, Sendable, Equatable {
    // 0. 대상 거래소 구분 및 NXT 프리마켓·애프터마켓 참여·청산 정책
    var exchangeOption: TradingExchangeOption
    var enableNXTPreMarket: Bool
    var autoLiquidateNXTPreMarket: Bool
    var enableNXTAfterMarket: Bool
    var autoLiquidateNXTAfterMarket: Bool
    
    // 1. 서버 도메인 및 WebSocket 엔드포인트
    var productionRestBaseURL: String
    var mockRestBaseURL: String
    var productionWebSocketURL: String
    var mockWebSocketURL: String
    
    // 2. 하위 호환용 엔드포인트 경로 및 호출·디버깅 로깅
    var tokenEndpoint: String
    var orderEndpoint: String
    var accountEndpoint: String
    var chartEndpoint: String
    var stockInfoEndpoint: String
    var mockRestRequestsPerSecond: Int
    var productionRestRequestsPerSecond: Int
    var enableApiCallLogging: Bool
    var enableDebugMode: Bool
    var diagnosticLogLevel: DiagnosticLogLevel
    
    // 2-1. 한국천문연구원(KASI) 특일 정보 OpenAPI 엔드포인트, 인증키 및 조회 연도(solYear)
    var kasiHolidayEndpointURL: String
    var kasiHolidayApiKey: String
    var kasiHolidayTargetYear: Int
    
    // 3. 거래비용(KRX 단일 vs NXT 메이커·테이커 차등) 및 주문 안전 마진
    var roundTripCostPercent: Double
    var nxtMakerRoundTripCostPercent: Double
    var nxtTakerRoundTripCostPercent: Double
    var buySafetyMarginPercent: Double
    
    // 4. 사용자 전략 정책: 정규장 마감 전 자동 일괄 청산 여부 및 시각 (시/분)
    var enableAutoLiquidateBeforeClose: Bool
    var autoLiquidateHour: Int
    var autoLiquidateMinute: Int
    // [SystemRuntimeSettings.swift - 블럭 2/5]
    /// 구버전 JSON 백업 파일과 호환되는 CodingKeys 정의 열거형
    private enum CodingKeys: String, CodingKey {
        case exchangeOption
        case enableNXTPreMarket
        case autoLiquidateNXTPreMarket
        case enableNXTAfterMarket
        case autoLiquidateNXTAfterMarket
        case productionRestBaseURL
        case mockRestBaseURL
        case productionWebSocketURL
        case mockWebSocketURL
        case tokenEndpoint
        case orderEndpoint
        case accountEndpoint
        case chartEndpoint
        case stockInfoEndpoint
        case mockRestRequestsPerSecond
        case productionRestRequestsPerSecond
        case enableApiCallLogging
        case enableDebugMode
        case diagnosticLogLevel
        case kasiHolidayEndpointURL
        case kasiHolidayApiKey
        case kasiHolidayTargetYear
        case roundTripCostPercent
        case nxtMakerRoundTripCostPercent
        case nxtTakerRoundTripCostPercent
        case buySafetyMarginPercent
        case enableAutoLiquidateBeforeClose
        case autoLiquidateHour
        case autoLiquidateMinute
    }
    
    /// 시스템 런타임 환경설정을 초기화하는 생성자
    init(
        exchangeOption: TradingExchangeOption,
        enableNXTPreMarket: Bool = true,
        autoLiquidateNXTPreMarket: Bool = true,
        enableNXTAfterMarket: Bool = false,
        autoLiquidateNXTAfterMarket: Bool = true,
        productionRestBaseURL: String,
        mockRestBaseURL: String,
        productionWebSocketURL: String,
        mockWebSocketURL: String,
        tokenEndpoint: String = "/oauth2/token",
        orderEndpoint: String = "/api/dostk/ordr",
        accountEndpoint: String = "/api/dostk/acnt",
        chartEndpoint: String = "/api/dostk/chart",
        stockInfoEndpoint: String = "/api/dostk/stkinfo",
        mockRestRequestsPerSecond: Int = 1,
        productionRestRequestsPerSecond: Int = 5,
        enableApiCallLogging: Bool = true,
        enableDebugMode: Bool = false,
        diagnosticLogLevel: DiagnosticLogLevel = .critical,
        kasiHolidayEndpointURL: String = Self.defaultKasiEndpointURL,
        kasiHolidayApiKey: String = "",
        kasiHolidayTargetYear: Int = Self.currentKSTYear(),
        roundTripCostPercent: Double,
        nxtMakerRoundTripCostPercent: Double = 0.198,
        nxtTakerRoundTripCostPercent: Double = 0.199,
        buySafetyMarginPercent: Double,
        enableAutoLiquidateBeforeClose: Bool = true,
        autoLiquidateHour: Int = 15,
        autoLiquidateMinute: Int = 20
    ) {
        self.exchangeOption = exchangeOption
        self.enableNXTPreMarket = enableNXTPreMarket
        self.autoLiquidateNXTPreMarket = autoLiquidateNXTPreMarket
        self.enableNXTAfterMarket = enableNXTAfterMarket
        self.autoLiquidateNXTAfterMarket = autoLiquidateNXTAfterMarket
        self.productionRestBaseURL = productionRestBaseURL
        self.mockRestBaseURL = mockRestBaseURL
        self.productionWebSocketURL = productionWebSocketURL
        self.mockWebSocketURL = mockWebSocketURL
        self.tokenEndpoint = tokenEndpoint
        self.orderEndpoint = orderEndpoint
        self.accountEndpoint = accountEndpoint
        self.chartEndpoint = chartEndpoint
        self.stockInfoEndpoint = stockInfoEndpoint
        self.mockRestRequestsPerSecond = max(1, mockRestRequestsPerSecond)
        self.productionRestRequestsPerSecond = max(1, productionRestRequestsPerSecond)
        self.enableApiCallLogging = enableApiCallLogging
        self.enableDebugMode = enableDebugMode
        self.diagnosticLogLevel = diagnosticLogLevel
        self.kasiHolidayEndpointURL = kasiHolidayEndpointURL
        self.kasiHolidayApiKey = kasiHolidayApiKey
        self.kasiHolidayTargetYear = kasiHolidayTargetYear
        self.roundTripCostPercent = roundTripCostPercent
        self.nxtMakerRoundTripCostPercent = nxtMakerRoundTripCostPercent
        self.nxtTakerRoundTripCostPercent = nxtTakerRoundTripCostPercent
        self.buySafetyMarginPercent = buySafetyMarginPercent
        self.enableAutoLiquidateBeforeClose = enableAutoLiquidateBeforeClose
        self.autoLiquidateHour = autoLiquidateHour
        self.autoLiquidateMinute = autoLiquidateMinute
    }
    // [SystemRuntimeSettings.swift - 블럭 3/5]
    /// 현재 서울 시간(KST) 기준 연도를 반환하는 정적 헬퍼 메서드
    static func currentKSTYear() -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return cal.component(.year, from: Date())
    }
    
    /// 한국천문연구원(KASI) 특일 정보 OpenAPI 기본 엔드포인트 URL 상수
    static let defaultKasiEndpointURL: String = {
        let host = "apis" + ".data.go.kr"
        return "https://" + host + "/B090041/openapi/service/SpcdeInfoService/getRestDeInfo"
    }()
    
    /// 구버전 JSON 백업 파일에서 신규 필드가 누락된 경우에도 안전하게 디코딩하는 생성자
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        exchangeOption = try container.decode(TradingExchangeOption.self, forKey: .exchangeOption)
        enableNXTPreMarket = try container.decodeIfPresent(Bool.self, forKey: .enableNXTPreMarket) ?? true
        autoLiquidateNXTPreMarket = try container.decodeIfPresent(Bool.self, forKey: .autoLiquidateNXTPreMarket) ?? true
        enableNXTAfterMarket = try container.decodeIfPresent(Bool.self, forKey: .enableNXTAfterMarket) ?? false
        autoLiquidateNXTAfterMarket = try container.decodeIfPresent(Bool.self, forKey: .autoLiquidateNXTAfterMarket) ?? true
        productionRestBaseURL = try container.decode(String.self, forKey: .productionRestBaseURL)
        mockRestBaseURL = try container.decode(String.self, forKey: .mockRestBaseURL)
        productionWebSocketURL = try container.decode(String.self, forKey: .productionWebSocketURL)
        mockWebSocketURL = try container.decode(String.self, forKey: .mockWebSocketURL)
        tokenEndpoint = try container.decodeIfPresent(String.self, forKey: .tokenEndpoint) ?? "/oauth2/token"
        orderEndpoint = try container.decodeIfPresent(String.self, forKey: .orderEndpoint) ?? "/api/dostk/ordr"
        accountEndpoint = try container.decodeIfPresent(String.self, forKey: .accountEndpoint) ?? "/api/dostk/acnt"
        chartEndpoint = try container.decodeIfPresent(String.self, forKey: .chartEndpoint) ?? "/api/dostk/chart"
        stockInfoEndpoint = try container.decodeIfPresent(String.self, forKey: .stockInfoEndpoint) ?? "/api/dostk/stkinfo"
        mockRestRequestsPerSecond = max(
            1,
            try container.decodeIfPresent(Int.self, forKey: .mockRestRequestsPerSecond) ?? 1
        )
        productionRestRequestsPerSecond = max(
            1,
            try container.decodeIfPresent(Int.self, forKey: .productionRestRequestsPerSecond) ?? 5
        )
        enableApiCallLogging = try container.decodeIfPresent(Bool.self, forKey: .enableApiCallLogging) ?? true
        enableDebugMode = try container.decodeIfPresent(Bool.self, forKey: .enableDebugMode) ?? false
        diagnosticLogLevel = try container.decodeIfPresent(DiagnosticLogLevel.self, forKey: .diagnosticLogLevel) ?? .critical
        kasiHolidayEndpointURL = try container.decodeIfPresent(String.self, forKey: .kasiHolidayEndpointURL) ?? Self.defaultKasiEndpointURL
        kasiHolidayApiKey = try container.decodeIfPresent(String.self, forKey: .kasiHolidayApiKey) ?? ""
        kasiHolidayTargetYear = try container.decodeIfPresent(Int.self, forKey: .kasiHolidayTargetYear) ?? Self.currentKSTYear()
        roundTripCostPercent = try container.decode(Double.self, forKey: .roundTripCostPercent)
        nxtMakerRoundTripCostPercent = try container.decodeIfPresent(Double.self, forKey: .nxtMakerRoundTripCostPercent) ?? 0.198
        nxtTakerRoundTripCostPercent = try container.decodeIfPresent(Double.self, forKey: .nxtTakerRoundTripCostPercent) ?? 0.199
        buySafetyMarginPercent = try container.decode(Double.self, forKey: .buySafetyMarginPercent)
        enableAutoLiquidateBeforeClose = try container.decodeIfPresent(Bool.self, forKey: .enableAutoLiquidateBeforeClose) ?? true
        autoLiquidateHour = try container.decodeIfPresent(Int.self, forKey: .autoLiquidateHour) ?? 15
        autoLiquidateMinute = try container.decodeIfPresent(Int.self, forKey: .autoLiquidateMinute) ?? 20
    }

    /// REST 초당 제한값을 양의 정수로 정규화해 저장·적용하는 메서드
    func normalizedRateLimitSettings() -> SystemRuntimeSettings {
        var normalized = self
        normalized.mockRestRequestsPerSecond = max(1, mockRestRequestsPerSecond)
        normalized.productionRestRequestsPerSecond = max(1, productionRestRequestsPerSecond)
        return normalized
    }
    // [SystemRuntimeSettings.swift - 블럭 4/5]
    /// 초기 기본 시스템 런타임 환경설정 상수
    static let `default`: SystemRuntimeSettings = {
        let prodHost = "api" + ".kiwoom.com"
        let mockHost = "mockapi" + ".kiwoom.com"
        return SystemRuntimeSettings(
            exchangeOption: .krx,
            enableNXTPreMarket: true,
            autoLiquidateNXTPreMarket: true,
            enableNXTAfterMarket: false,
            autoLiquidateNXTAfterMarket: true,
            productionRestBaseURL: "https://" + prodHost,
            mockRestBaseURL: "https://" + mockHost,
            productionWebSocketURL: "wss://" + prodHost + ":10000",
            mockWebSocketURL: "wss://" + mockHost + ":10000",
            tokenEndpoint: "/oauth2/token",
            orderEndpoint: "/api/dostk/ordr",
            accountEndpoint: "/api/dostk/acnt",
            chartEndpoint: "/api/dostk/chart",
            stockInfoEndpoint: "/api/dostk/stkinfo",
            enableApiCallLogging: true,
            enableDebugMode: false,
            kasiHolidayEndpointURL: defaultKasiEndpointURL,
            kasiHolidayApiKey: "",
            kasiHolidayTargetYear: currentKSTYear(),
            roundTripCostPercent: 0.20,
            nxtMakerRoundTripCostPercent: 0.198,
            nxtTakerRoundTripCostPercent: 0.199,
            buySafetyMarginPercent: 0.05,
            enableAutoLiquidateBeforeClose: true,
            autoLiquidateHour: 15,
            autoLiquidateMinute: 20
        )
    }()
}

private nonisolated let systemSettingsLock = NSLock()
private nonisolated(unsafe) var cachedSystemSettings: SystemRuntimeSettings?

/// 어느 스레드(Actor/MainActor)에서든 즉시 최신 설정을 조회하고 SwiftData 영구 저장소·Keychain과 동기화하는 설정 저장소
nonisolated enum SystemSettingsStore {
    private static let keychain = KeychainCredentialStore()
    
    /// 스레드 안전 메모리 캐시 및 SwiftData 영구 저장소에서 최신 설정을 반환하는 계산 프로퍼티
    static var current: SystemRuntimeSettings {
        systemSettingsLock.lock()
        if let cached = cachedSystemSettings {
            systemSettingsLock.unlock()
            return cached
        }
        systemSettingsLock.unlock()
        
        var resolved: SystemRuntimeSettings?
        if Thread.isMainThread {
            resolved = MainActor.assumeIsolated { loadFromSwiftData() }
        } else {
            resolved = DispatchQueue.main.sync {
                MainActor.assumeIsolated { loadFromSwiftData() }
            }
        }
        
        var finalSettings = resolved ?? .default
        if finalSettings.kasiHolidayTargetYear < 2000 || finalSettings.kasiHolidayTargetYear > 2100 {
            finalSettings.kasiHolidayTargetYear = SystemRuntimeSettings.currentKSTYear()
        }
        
        let keychainKasiKey = keychain.loadKasiHolidayApiKey()
        if !keychainKasiKey.isEmpty {
            finalSettings.kasiHolidayApiKey = keychainKasiKey
        } else if !finalSettings.kasiHolidayApiKey.isEmpty {
            keychain.saveKasiHolidayApiKey(finalSettings.kasiHolidayApiKey)
        }
        
        systemSettingsLock.lock()
        cachedSystemSettings = finalSettings
        systemSettingsLock.unlock()
        return finalSettings
    }
    // [SystemRuntimeSettings.swift - 블럭 5/5]
    /// 상단 헤더바 디버깅 온/오프 스위치 상태를 즉시 반영하고 SwiftData에 영구 저장하는 헬퍼 메서드
    static func setDebugModeEnabled(_ enabled: Bool) {
        var updated = current
        guard updated.enableDebugMode != enabled else { return }
        updated.enableDebugMode = enabled
        save(updated)
    }
    
    /// 변경된 시스템 설정을 메모리 캐시·SwiftData·Keychain에 영구 저장하는 메서드
    static func save(_ settings: SystemRuntimeSettings) {
        let normalizedSettings = settings.normalizedRateLimitSettings()
        keychain.saveKasiHolidayApiKey(normalizedSettings.kasiHolidayApiKey)
        var sanitized = normalizedSettings
        sanitized.kasiHolidayApiKey = ""
        
        var updatedFull = normalizedSettings
        let keychainKasiKey = keychain.loadKasiHolidayApiKey()
        if !keychainKasiKey.isEmpty {
            updatedFull.kasiHolidayApiKey = keychainKasiKey
        }
        
        systemSettingsLock.lock()
        cachedSystemSettings = updatedFull
        systemSettingsLock.unlock()
        
        if let encoded = try? JSONEncoder().encode(sanitized) {
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    AppPersistentSwiftDataStore.saveSystemSettingsData(encoded)
                }
            } else {
                Task { @MainActor in
                    AppPersistentSwiftDataStore.saveSystemSettingsData(encoded)
                }
            }
        }
    }
    
    /// 모든 시스템 환경설정 및 KiwoomEndpoints.json을 초기 기본값으로 초기화하는 메서드
    static func resetToDefault() {
        keychain.saveKasiHolidayApiKey("")
        _ = KiwoomEndpointStore.resetToDefault()
        
        systemSettingsLock.lock()
        cachedSystemSettings = .default
        systemSettingsLock.unlock()
        
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                AppPersistentSwiftDataStore.deleteSystemSettingsData()
            }
        } else {
            Task { @MainActor in
                AppPersistentSwiftDataStore.deleteSystemSettingsData()
            }
        }
    }
    
    /// SwiftData 영구 저장소에서 시스템 환경설정 바이트를 디코딩하는 내부 헬퍼 메서드
    @MainActor
    private static func loadFromSwiftData() -> SystemRuntimeSettings {
        if let swiftDataBytes = AppPersistentSwiftDataStore.loadSystemSettingsData(),
           let decoded = try? JSONDecoder().decode(SystemRuntimeSettings.self, from: swiftDataBytes) {
            return decoded
        }
        return .default
    }
}
