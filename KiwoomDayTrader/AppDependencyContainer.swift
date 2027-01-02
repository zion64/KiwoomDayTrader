// [AppDependencyContainer.swift - 블럭 1/6]
// ============================================================================
// 파일명: AppDependencyContainer.swift
// 설명: Keychain 인증 정보, SwiftData 영구 바스켓 연동, 앱 종료 시 토큰 폐기(au10002) 및 DI 조립 컨테이너 모듈
// 변경이력:
// 1. 2026-12-26 17:02, 시뮬레이션 실행 중 가상 예수금 변경 시 스트림·자동매매를 중단하지 않고 예수금만 즉시 갱신
// 2. 2026-12-26 18:10, 시뮬레이션 모드 기본 예수금을 50,000,000원으로 설정하고 종목당 투입한도액을 예수금의 20%로 자동 세팅
// 3. 2026-12-26 21:58, KiwoomOrderClient의 REST API 호출 URL 로깅 콜백을 AutoTradingCoordinator 시스템 로그에 연결
// 4. 2026-12-26 23:05, 분봉차트를 제외한 모든 키움 REST API 클라이언트(토큰·계좌·주문·종목조회·전종목목록)의 URL 로깅 콜백 연결
// 5. 2026-12-27 00:02, 시뮬레이션 모드 중에도 API 키가 유효하면 DB 갱신(ka10099) 및 종목조회(ka10001) REST 호출·URL 로깅 허용 및 약한 참조 적용
// 6. 2026-12-27 10:20, MarketOverviewIndexService에 공유 KiwoomAuthManager·ApiRateLimiter(.backgroundQuery)·URL 로깅 연결 메서드 추가
// 7. 2026-12-27 22:22, 하드코딩된 초기 바스켓 제거 및 AppPersistentSwiftDataStore.loadWatchlist() 동기화로 좌·우 바스켓 종목 100% 일치 보장
// 8. 2026-12-29 08:22, KiwoomWebSocketClient 연결·로그인·증분구독·종료 수명주기 로그 콜백을 AutoTradingCoordinator 시스템 로그에 연결
// 9. 2026-12-30 07:28, AutoTradingCoordinator에 명시적 isSimulationMode 파라미터 전달 및 SwiftData 저장 실패 오류 시스템 로그 표면화 연결
// 10. 2026-12-31 19:52, 앱 종료 및 인증정보 교체 시 WebSocket 종료 후 명시적 토큰 폐기(au10002)를 수행하는 performGracefulTerminationCleanup() 추가
// 11. 2027-01-01 11:46, 공식 키움 API 명세 변경 감시 서비스를 앱 전역 의존성으로 조립
// 12. 2027-01-02 12:42, Copilot, 주문 API 호출을 진단 수준과 무관한 감사 기록으로 전달
// 13. 2027-01-02 19:15, Copilot, WebSocket 명세 감시 상태를 REST 기준선과 분리해 조립
// ============================================================================

import Foundation
import Combine

/// 애플리케이션 전역 의존성 조립 및 생명주기 관리 컨테이너 클래스
@MainActor
final class AppDependencyContainer: ObservableObject {
    @Published private(set) var currentCredentials: ApiCredentials
    @Published private(set) var isSimulationMode: Bool = false
    @Published private(set) var simulationInitialDeposit: Int = 50_000_000
    @Published private(set) var stateActor: TradingStateActor
    @Published private(set) var authManager: AuthManagingProtocol
    @Published private(set) var rateLimiter: ApiRateLimiter
    @Published private(set) var marketStream: MarketStreamProtocol
    @Published private(set) var orderExecutor: OrderExecutingProtocol
    @Published private(set) var accountClient: AccountQueryingProtocol
    @Published private(set) var nameResolver: StockNameResolver
    @Published private(set) var strategyEngine: BasketStrategyEngine
    @Published private(set) var scheduler: MarketScheduler
    @Published private(set) var coordinator: AutoTradingCoordinator
    @Published private(set) var apiSpecMonitor: KiwoomAPISpecMonitor
    @Published private(set) var webSocketAPISpecMonitor: KiwoomWebSocketAPISpecMonitor
    
    private let credentialStore: CredentialStoringProtocol
    private var activeSimulationEnvironment: SimulatedMarketEnvironment?
    private var savedBudgetPerSymbol: Int
    
    // [AppDependencyContainer.swift - 블럭 2/6]
    init(
        credentialStore: CredentialStoringProtocol? = nil,
        initialWatchlist: [String]? = nil,
        maxBudgetPerSymbol: Int = 1_000_000
    ) {
        let resolvedStore = credentialStore ?? KeychainCredentialStore()
        self.credentialStore = resolvedStore
        self.savedBudgetPerSymbol = maxBudgetPerSymbol
        self.apiSpecMonitor = KiwoomAPISpecMonitor()
        self.webSocketAPISpecMonitor = KiwoomWebSocketAPISpecMonitor()
        
        let loadedCredentials = (try? resolvedStore.loadCredentials()) ?? .empty
        self.currentCredentials = loadedCredentials
        
        let resolvedWatchlist = initialWatchlist ?? AppPersistentSwiftDataStore.loadWatchlist()
        
        let built = Self.buildPipeline(
            credentials: loadedCredentials,
            isSimulationMode: false,
            simulationDeposit: 50_000_000,
            watchlist: resolvedWatchlist,
            maxBudgetPerSymbol: maxBudgetPerSymbol
        )
        self.stateActor = built.stateActor
        self.authManager = built.authManager
        self.rateLimiter = built.rateLimiter
        self.marketStream = built.marketStream
        self.orderExecutor = built.orderExecutor
        self.accountClient = built.accountClient
        self.nameResolver = built.nameResolver
        self.strategyEngine = built.strategyEngine
        self.scheduler = built.scheduler
        self.coordinator = built.coordinator
        self.activeSimulationEnvironment = built.simulationEnvironment
    }
    
    /// 앱 정상 종료 시 WebSocket 세션을 종료하고 보유 중인 OAuth 토큰을 키움 서버에 명시적으로 폐기(au10002)하는 메서드
    func performGracefulTerminationCleanup() async {
        if coordinator.isRunning {
            await coordinator.stopTrading()
        } else {
            await marketStream.disconnect()
        }
        await authManager.revokeCurrentToken()
        await coordinator.journalService.flushAuditLogs()
    }
    
    // [AppDependencyContainer.swift - 블럭 3/6]
    /// 시황 지수 서비스(MarketOverviewIndexService)에 현재 파이프라인의 공유 토큰·유량제한·URL 로깅 콜백을 바인딩하는 메서드
    func bindMarketIndexService(_ indexService: MarketOverviewIndexService) {
        let activeCoordinator = self.coordinator
        indexService.bindCredentialsProvider { [weak self] in
            self?.currentCredentials ?? .empty
        }
        indexService.bindSharedKiwoomPipeline(
            authManager: self.authManager,
            rateLimiter: self.rateLimiter,
            logCallback: { [weak activeCoordinator] symbol, message, isError in
                activeCoordinator?.recordApiCallLog(symbol: symbol, message: message, isError: isError)
            }
        )
    }

    /// 현재 투자환경에 저장된 REST 초당 제한을 공유 리미터에 적용하는 메서드
    func applyCurrentRateLimitSettings() async {
        let settings = SystemSettingsStore.current
        let requestsPerSecond = currentCredentials.isMockTrading
            ? settings.mockRestRequestsPerSecond
            : settings.productionRestRequestsPerSecond
        await rateLimiter.updateRequestsPerSecond(requestsPerSecond)
    }
    
    /// 휴장일 백테스트/리플레이용 가상 시뮬레이션 모드를 켜거나 끄고 즉시 가상 잔고(예수금의 20% 한도)를 세팅하는 메서드
    func toggleSimulationMode(_ enabled: Bool) async {
        if coordinator.isRunning {
            await coordinator.stopTrading()
        }
        self.isSimulationMode = enabled
        if enabled {
            self.savedBudgetPerSymbol = max(10_000, simulationInitialDeposit / 5)
        }
        rebuildInternalPipeline()
        if enabled {
            await coordinator.refreshAccountSummary()
        }
    }
    
    /// 실시간 시세수신이나 자동매매를 중단하지 않고 시뮬레이션 주문가능 예수금과 20% 종목당 투입한도액을 즉시 변경하는 메서드
    func updateSimulationDeposit(_ newDeposit: Int) async {
        guard newDeposit >= 100_000 else { return }
        self.simulationInitialDeposit = newDeposit
        let twentyPercentBudget = max(10_000, newDeposit / 5)
        self.savedBudgetPerSymbol = twentyPercentBudget
        if isSimulationMode, let simEnv = activeSimulationEnvironment {
            await simEnv.updateDepositAmount(newDeposit)
            await coordinator.updateTradingConfiguration(newBudget: twentyPercentBudget)
            await coordinator.refreshAccountSummary()
        }
    }
    
    /// 새로운 API 인증 정보 및 실전/모의투자 설정을 Keychain에 저장하고 기존 토큰 폐기 후 파이프라인을 갱신하는 메서드
    func applyNewCredentials(_ credentials: ApiCredentials) throws {
        try credentialStore.saveCredentials(credentials)
        let previousAuth = self.authManager
        Task {
            await previousAuth.revokeCurrentToken()
        }
        self.currentCredentials = credentials
        rebuildInternalPipeline()
    }
    
    /// Keychain에 저장된 인증 정보를 삭제하고 기존 토큰 폐기 후 빈 인증 상태로 파이프라인을 초기화하는 메서드
    func clearSavedCredentials() throws {
        try credentialStore.deleteCredentials()
        let previousAuth = self.authManager
        Task {
            await previousAuth.revokeCurrentToken()
        }
        self.currentCredentials = .empty
        rebuildInternalPipeline()
    }
    
    // [AppDependencyContainer.swift - 블럭 4/6]
    /// 현재 SwiftData 바스켓과 인증·시뮬레이션 설정을 바탕으로 하위 의존성 객체 그래프를 재구성하는 내부 메서드
    private func rebuildInternalPipeline() {
        let currentWatchlist = AppPersistentSwiftDataStore.loadWatchlist()
        let built = Self.buildPipeline(
            credentials: currentCredentials,
            isSimulationMode: isSimulationMode,
            simulationDeposit: simulationInitialDeposit,
            watchlist: currentWatchlist,
            maxBudgetPerSymbol: savedBudgetPerSymbol
        )
        self.stateActor = built.stateActor
        self.authManager = built.authManager
        self.rateLimiter = built.rateLimiter
        self.marketStream = built.marketStream
        self.orderExecutor = built.orderExecutor
        self.accountClient = built.accountClient
        self.nameResolver = built.nameResolver
        self.strategyEngine = built.strategyEngine
        self.scheduler = built.scheduler
        self.coordinator = built.coordinator
        self.activeSimulationEnvironment = built.simulationEnvironment
    }
    
    /// 시뮬레이션 여부에 따라 가상 클라이언트 또는 키움 API 실제 클라이언트를 조립하는 정적 팩토리 메서드
    private static func buildPipeline(
        credentials: ApiCredentials,
        isSimulationMode: Bool,
        simulationDeposit: Int,
        watchlist: [String],
        maxBudgetPerSymbol: Int
    ) -> (
        stateActor: TradingStateActor,
        authManager: AuthManagingProtocol,
        rateLimiter: ApiRateLimiter,
        marketStream: MarketStreamProtocol,
        orderExecutor: OrderExecutingProtocol,
        accountClient: AccountQueryingProtocol,
        nameResolver: StockNameResolver,
        strategyEngine: BasketStrategyEngine,
        scheduler: MarketScheduler,
        coordinator: AutoTradingCoordinator,
        simulationEnvironment: SimulatedMarketEnvironment?
    ) {
        let sharedStateActor = TradingStateActor()
        let kiwoomAuth = KiwoomAuthManager(
            isMockTrading: credentials.isMockTrading,
            appKey: credentials.appKey,
            appSecret: credentials.appSecret
        )
        let rateLimiter = ApiRateLimiter.forEnvironment(isMockTrading: credentials.isMockTrading)
        
        // [AppDependencyContainer.swift - 블럭 5/6]
        let resolvedStream: MarketStreamProtocol
        let resolvedOrderExecutor: OrderExecutingProtocol
        let resolvedAccountClient: AccountQueryingProtocol
        let resolvedStockInfoClient: StockInfoQueryingProtocol?
        let resolvedStockListClient: KiwoomStockListClient?
        let resolvedMinuteChartClient: MinuteChartQueryingProtocol?
        let resolvedSimEnv: SimulatedMarketEnvironment?
        
        var rawKiwoomWebSocketClient: KiwoomWebSocketClient?
        var rawKiwoomOrderClient: KiwoomOrderClient?
        var rawKiwoomAccountClient: KiwoomAccountClient?
        var rawKiwoomStockInfoClient: KiwoomStockInfoClient?
        var rawKiwoomStockListClient: KiwoomStockListClient?
        
        if credentials.isValid {
            let stockInfoClient = KiwoomStockInfoClient(
                isMockTrading: credentials.isMockTrading,
                authManager: kiwoomAuth,
                rateLimiter: rateLimiter
            )
            rawKiwoomStockInfoClient = stockInfoClient
            resolvedStockInfoClient = stockInfoClient
            
            let stockListClient = KiwoomStockListClient(
                isMockTrading: credentials.isMockTrading,
                authManager: kiwoomAuth,
                rateLimiter: rateLimiter
            )
            rawKiwoomStockListClient = stockListClient
            resolvedStockListClient = stockListClient
        } else {
            resolvedStockInfoClient = nil
            resolvedStockListClient = nil
        }
        
        if isSimulationMode {
            let simEnv = SimulatedMarketEnvironment(initialDeposit: simulationDeposit)
            resolvedSimEnv = simEnv
            resolvedStream = SimulatedWebSocketClient(environment: simEnv, tickIntervalSeconds: 0.35)
            resolvedOrderExecutor = SimulatedOrderClient(environment: simEnv)
            resolvedAccountClient = SimulatedAccountClient(environment: simEnv)
            resolvedMinuteChartClient = nil
        } else {
            resolvedSimEnv = nil
            let wsClient = KiwoomWebSocketClient(
                isMockTrading: credentials.isMockTrading,
                authManager: kiwoomAuth
            )
            rawKiwoomWebSocketClient = wsClient
            resolvedStream = wsClient
            
            let rawOrderClient = KiwoomOrderClient(
                isMockTrading: credentials.isMockTrading,
                authManager: kiwoomAuth,
                accountNumber: credentials.accountNumber,
                accountProductCode: credentials.accountProductCode
            )
            rawKiwoomOrderClient = rawOrderClient
            resolvedOrderExecutor = RateLimitedOrderExecutor(
                wrappedExecutor: rawOrderClient,
                rateLimiter: rateLimiter
            )
            let rawAccountClient = KiwoomAccountClient(
                isMockTrading: credentials.isMockTrading,
                authManager: kiwoomAuth
            )
            rawKiwoomAccountClient = rawAccountClient
            resolvedAccountClient = RateLimitedAccountClient(
                wrappedClient: rawAccountClient,
                rateLimiter: rateLimiter
            )
            resolvedMinuteChartClient = KiwoomMinuteChartClient(
                isMockTrading: credentials.isMockTrading,
                authManager: kiwoomAuth,
                rateLimiter: rateLimiter
            )
        }
        
        // [AppDependencyContainer.swift - 블럭 6/6]
        let resolver = StockNameResolver(
            stockInfoClient: resolvedStockInfoClient,
            stockListClient: resolvedStockListClient,
            isSimulationMode: isSimulationMode
        )
        let defaultStrategy = PriceDefenseMomentumStrategy()
        let engine = BasketStrategyEngine(
            initialSymbols: watchlist,
            strategy: defaultStrategy,
            stateActor: sharedStateActor
        )
        let marketScheduler = MarketScheduler(
            stateActor: sharedStateActor,
            isSimulationOverride: isSimulationMode
        )
        let tradingCoordinator = AutoTradingCoordinator(
            marketStream: resolvedStream,
            strategyEngine: engine,
            orderExecutor: resolvedOrderExecutor,
            accountClient: resolvedAccountClient,
            minuteChartClient: resolvedMinuteChartClient,
            nameResolver: resolver,
            stateActor: sharedStateActor,
            scheduler: marketScheduler,
            maxBudgetPerSymbol: maxBudgetPerSymbol,
            isSimulationMode: isSimulationMode
        )
        
        AppPersistentSwiftDataStore.setPersistenceErrorHandler { [weak tradingCoordinator] errorMessage in
            tradingCoordinator?.journalService.appendLog(level: .error, message: errorMessage)
        }
        if let initError = AppPersistentSwiftDataStore.lastPersistenceErrorMessage {
            tradingCoordinator.journalService.appendLog(level: .error, message: initError)
        }
        
        let shouldSyncCatalog = credentials.isValid
        
        Task { [weak tradingCoordinator] in
            if let wsClient = rawKiwoomWebSocketClient {
                await wsClient.setWebSocketLogCallback { symbol, message, isError in
                    Task { @MainActor in
                        tradingCoordinator?.recordWebSocketLifecycleLog(symbol: symbol, message: message, isError: isError)
                    }
                }
            }
            await kiwoomAuth.setApiLogCallback { symbol, message, isError in
                Task { @MainActor in
                    tradingCoordinator?.recordApiCallLog(symbol: symbol ?? "-", message: message, isError: isError)
                }
            }
            if let orderClient = rawKiwoomOrderClient {
                await orderClient.setApiLogCallback { symbol, message, isError in
                    Task { @MainActor in
                        tradingCoordinator?.recordApiCallLog(symbol: symbol, message: message, isError: isError, persistToAudit: true)
                    }
                }
            }
            if let accountClient = rawKiwoomAccountClient {
                await accountClient.setApiLogCallback { symbol, message, isError in
                    Task { @MainActor in
                        tradingCoordinator?.recordApiCallLog(symbol: symbol ?? "-", message: message, isError: isError)
                    }
                }
            }
            if let stockInfoClient = rawKiwoomStockInfoClient {
                await stockInfoClient.setApiLogCallback { symbol, message, isError in
                    Task { @MainActor in
                        tradingCoordinator?.recordApiCallLog(symbol: symbol ?? "-", message: message, isError: isError)
                    }
                }
            }
            if let stockListClient = rawKiwoomStockListClient {
                await stockListClient.setApiLogCallback { symbol, message, isError in
                    Task { @MainActor in
                        tradingCoordinator?.recordApiCallLog(symbol: symbol ?? "-", message: message, isError: isError)
                    }
                }
            }
            
            if shouldSyncCatalog {
                await resolver.syncFullMarketCatalog()
            }
        }
        
        return (
            sharedStateActor,
            kiwoomAuth,
            rateLimiter,
            resolvedStream,
            resolvedOrderExecutor,
            resolvedAccountClient,
            resolver,
            engine,
            marketScheduler,
            tradingCoordinator,
            resolvedSimEnv
        )
    }
}
