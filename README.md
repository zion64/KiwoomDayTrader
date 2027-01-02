# KiwoomDayTrader — OOA/OOD 역공학 산출물

> 기준 스냅샷: 2026-12-29 작업 트리
> 목적: 기존 구현으로부터 시스템 경계, 도메인 개념, 주요 동작 및 설계 구조를 복원한다.
> 범위: 애플리케이션 구조와 핵심 거래·시세·저장 흐름을 중심으로 분석했다. 외부 키움/KASI API 계약과 실제 계좌 동작은 코드만으로 독립 검증할 수 없다.

## 1. 요약

이 앱은 macOS SwiftUI 클라이언트로, 실시간 국내주식 시세를 받아 전략을 평가하고 자동·수동 주문을 실행한다. 구현은 **SwiftUI + ObservableObject 기반 프레젠테이션**, `AppDependencyContainer`의 수동 의존성 조립, `@MainActor` 애플리케이션 서비스, 네트워크·상태 관리 `actor`, 프로토콜 기반 실전/시뮬레이션 구현, SwiftData 및 Keychain 영속화를 조합한다.

현재 구조는 역할이 대체로 식별되지만, “경량 조율자”까지 완료된 상태는 아니다. 작업 트리 기준 `AutoTradingCoordinator.swift`는 612행, `OrderExecutionOrchestrator.swift`는 636행이다. 책임 일부가 협력 객체로 옮겨졌으나 주문 오케스트레이터도 자동·수동 주문, 청산, 계좌 동기화, 손익 계산을 함께 담당한다.

### 주요 구성

| 계층 | 주요 책임 | 대표 구현 |
|---|---|---|
| 프레젠테이션 | 대시보드, 설정, 바스켓/전략 입력, 실시간 지표·차트·로그 표시 | `TradingDashboardView`, `TradingDashboardViewModel` 및 SwiftUI 화면들 |
| 조립·애플리케이션 | 객체 그래프 생성, 시뮬레이션 전환, 시장·거래 흐름 조율 | `AppDependencyContainer`, `AutoTradingCoordinator` |
| 응용 서비스 | 피드 배치·워밍업, 주문 실행·계좌 반영, 감사 로그·CSV | `MarketFeedBatchProcessor`, `OrderExecutionOrchestrator`, `TradingJournalAndAuditService` |
| 도메인 | 전략 평가, 시장 컨텍스트, 주문·리스크 규칙, 거래 비용 | `BasketStrategyEngine`, 전략 구현체, `TradeRiskGuardEvaluator`, 도메인 모델 |
| 인프라 | Kiwoom REST/WS, 시뮬레이터, Keychain, SwiftData, CSV, KASI/외부 지수 조회 | `Kiwoom*Client`, `Simulated*`, 저장소·서비스 구현 |

## 2. OOA — 분석 모델

### 2.1 시스템 경계와 외부 액터

```mermaid
flowchart LR
    Operator[운영자]
    App[KiwoomDayTrader macOS 앱]
    KiwoomREST[Kiwoom REST API]
    KiwoomWS[Kiwoom WebSocket]
    KASI[KASI 휴장일 OpenAPI]
    IndexFeeds[Yahoo Finance / CNBC / Stooq]
    Keychain[macOS Keychain]
    SwiftData[(SwiftData 저장소들)]
    Files[Documents CSV / 설정 백업]
    macOS[macOS 알림·Finder]

    Operator <--> App
    App <--> KiwoomREST
    App <--> KiwoomWS
    App <--> KASI
    App <--> IndexFeeds
    App <--> Keychain
    App <--> SwiftData
    App <--> Files
    App --> macOS
```

**운영자**는 인증정보·거래소·전략·바스켓을 설정하고, 시세/자동매매를 켜거나 끄며, 수동 주문·긴급정지·일지 내보내기를 실행한다. 키움 REST는 OAuth 토큰, 종목/계좌/분봉 조회와 주문을 제공하고, 키움 WebSocket은 체결·호가·주문체결·지수·종목 참조정보·장 운영 이벤트를 제공한다. KASI는 휴장일/특별 거래일 데이터 공급자다. 일부 해외 지수는 별도 시세 소스에서 폴백한다.

### 2.2 주요 유스케이스

| 유스케이스 | 주요 협력자 | 결과 |
|---|---|---|
| 인증 및 거래 환경 구성 | `KiwoomDayTraderApp` → `AppDependencyContainer` → `KeychainCredentialStore` | 실전/모의 인증·객체 그래프 준비 |
| 바스켓 및 전략 프리셋 관리 | `TradingDashboardViewModel` → `AppPersistentSwiftDataStore` / `BasketStrategyEngine` | 그룹별 감시 종목과 전략 설정 저장·적용 |
| 실시간 시세 감시 | `AutoTradingCoordinator` → `MarketStreamProtocol` → `MarketFeedBatchProcessor` | 틱, 호가, 지표, 캔들 UI 반영 |
| 자동매매 | 전략 엔진 → 리스크 평가 → 주문 오케스트레이터 → 주문 실행기 | 진입/청산 주문, 로그, 계좌·포지션 상태 갱신 |
| 수동 주문 및 전량 청산 | 대시보드 → `AutoTradingCoordinator` → `OrderExecutionOrchestrator` | 주문 실행 후 잔고 및 매매 기록 갱신 |
| 시장 상태·사이드카 대응 | 0s 스트림 → `MarketScheduler` | 장 상태 전환, 신규 매수 차단, 정책상 청산 |
| 거래 내역 감사·내보내기 | `TradingJournalAndAuditService` → `TradingAuditLogStoreActor` / `TradeJournalExporter` | 핵심 로그 영속화, CSV 생성 |
| 시뮬레이션 | 시뮬레이션 클라이언트 → `SimulatedMarketEnvironment` | 합성 틱·가상 계좌·주문으로 실전 경로 일부 재사용 |

### 2.3 핵심 도메인 개념

```mermaid
classDiagram
    class WatchlistGroupEntity {
      groupID
      name
      basketType
      isActive
      isSystemProtected
    }
    class WatchlistItemEntity {
      groupSymbolKey
      symbol
      sortOrder
    }
    class StockMasterEntity {
      symbol
      name
      marketType
      nxtEnable
    }
    class StrategyPresetEntity {
      presetIDString
      name
      payloadJSON
    }
    class SymbolMarketContext {
      recentTicks
      oneMinuteBars
      intradayVWAP()
      movingAverageAngles()
    }
    class TradingStrategyProtocol {
      evaluateEntry()
      evaluateExit()
    }
    class TradeSignal {
      hold | buy | sell
    }
    class OrderRequest {
      symbol
      side
      orderType
      quantity
      price
      exchangeOption
    }
    class OrderResult {
      isSuccess
      orderNumber
      executedQuantity
      executedPrice
    }
    class AccountSummary {
      depositAmount
      holdings
      evaluation
    }
    class HoldingPosition {
      symbol
      quantity
      averageBuyPrice
      currentPrice
    }

    WatchlistGroupEntity "1" *-- "0..*" WatchlistItemEntity
    StockMasterEntity "0..1" <-- "0..*" WatchlistItemEntity : metadata
    StrategyPresetEntity "0..1" <-- "0..*" WatchlistGroupEntity : assignedPreset
    SymbolMarketContext --> TradingStrategyProtocol : evaluated by
    TradingStrategyProtocol --> TradeSignal : returns
    TradeSignal --> OrderRequest : may become
    OrderRequest --> OrderResult : executed by
    AccountSummary "1" *-- "0..*" HoldingPosition
```

#### 해석 및 실제 cardinality

- `SymbolMarketContext`는 종목별 최근 틱(최대 400개)과 1분봉(최대 300개)을 유지하고, 1/3/5/20분봉, VWAP, 매수 압력, 호가/심리 지표를 계산한다.
- `TradingStrategyProtocol` 구현체는 컨텍스트를 평가해 `hold`, `buy`, `sell` 시그널을 반환한다. 현재 주요 구현은 주가 방어 모멘텀과 VWAP 돌파 모멘텀이다.
- `WatchlistGroupEntity`는 여러 `WatchlistItemEntity`를 소유하며 삭제 시 항목을 cascade 삭제한다. 각 종목 항목은 종목 마스터에 선택적으로 연결된다.
- 각 바스켓은 0개 또는 1개의 프리셋을 지정할 수 있지만, `StrategyPresetEntity.basketGroups`는 배열이므로 저장 모델상 **하나의 프리셋을 여러 바스켓이 공유할 수 있다**. UI/주석의 “전담 1:1” 의도와 영속 모델의 실제 관계 cardinality는 일치하지 않는다.
- 주문 접수 결과(`OrderResult`)와 실제 체결 통보(`OrderExecutionNotice`)는 서로 다른 개념이어야 한다. 현재 코드의 처리 방식은 아래 설계 검증 항목에 기록했다.

## 3. OOD — 설계 모델

### 3.1 런타임 컴포넌트와 의존 방향

```mermaid
flowchart TB
    subgraph Presentation[프레젠테이션]
        App[KiwoomDayTraderApp]
        Dashboard[TradingDashboardView]
        VM[TradingDashboardViewModel]
        Screens[대시보드·설정·차트·로그·일지 화면]
    end

    subgraph Composition[조립·애플리케이션]
        Container[AppDependencyContainer]
        Coordinator[AutoTradingCoordinator]
        Scheduler[MarketScheduler]
    end

    subgraph Services[응용 서비스]
        Feed[MarketFeedBatchProcessor]
        Orders[OrderExecutionOrchestrator]
        Journal[TradingJournalAndAuditService]
        Risk[TradeRiskGuardEvaluator]
        Index[MarketOverviewIndexService]
    end

    subgraph Domain[도메인]
        Engine[BasketStrategyEngine actor]
        Context[SymbolMarketContext]
        Strategy[TradingStrategyProtocol implementations]
        State[TradingStateActor]
    end

    subgraph Ports[프로토콜 경계]
        StreamPort[MarketStreamProtocol]
        OrderPort[OrderExecutingProtocol]
        AccountPort[AccountQueryingProtocol]
        AuthPort[AuthManagingProtocol]
        RatePort[RateLimitingProtocol]
        ChartPort[MinuteChartQueryingProtocol]
        StockInfoPort[StockInfoQueryingProtocol]
    end

    subgraph Adapters[인프라 어댑터]
        KiwoomWS[KiwoomWebSocketClient]
        SimWS[SimulatedWebSocketClient]
        Rest[Kiwoom REST actors]
        Sim[Simulated account/order/environment]
        Stores[Keychain + SwiftData + CSV]
    end

    App --> Dashboard
    Dashboard --> VM
    Dashboard --> Container
    VM --> Container
    Container --> Coordinator
    Container --> Scheduler
    Coordinator --> Feed
    Coordinator --> Orders
    Coordinator --> Journal
    Coordinator --> Engine
    Coordinator --> Scheduler
    Coordinator --> Index
    Engine --> Context
    Engine --> Strategy
    Engine --> State
    Orders --> Risk
    Orders --> State
    Orders --> Journal
    Feed --> Engine
    Coordinator --> StreamPort
    Orders --> OrderPort
    Orders --> AccountPort
    Rest --> AuthPort
    Rest --> RatePort
    Feed --> ChartPort
    Feed --> StockInfoPort
    KiwoomWS -. conforms to .-> StreamPort
    SimWS -. conforms to .-> StreamPort
    Journal --> Stores
    Container --> Stores
```

프로토콜은 외부 연결을 대체 가능하게 만든다. 실전/모의 모드는 `MarketStreamProtocol`, `OrderExecutingProtocol`, `AccountQueryingProtocol`의 서로 다른 구현을 컨테이너가 선택한다. 네트워크 클라이언트와 속도 제한기는 Swift `actor`로 격리되고, UI에 노출되는 뷰 모델·조율자·피드/주문/일지 서비스는 대체로 `@MainActor`에서 동작한다.

### 3.2 실시간 스트림 시작·배치 흐름

```mermaid
sequenceDiagram
    actor Operator as 운영자
    participant View as TradingDashboardView
    participant Container as AppDependencyContainer
    participant Coord as AutoTradingCoordinator
    participant Stream as MarketStreamProtocol
    participant WS as KiwoomWebSocketClient
    participant Engine as BasketStrategyEngine
    participant Feed as MarketFeedBatchProcessor
    participant Scheduler as MarketScheduler

    Operator->>View: 인증 또는 시뮬레이션 상태에서 대시보드 실행
    View->>Container: 현재 coordinator / pipeline 사용
    View->>Coord: startMarketStreaming(watchlist)
    Coord->>Engine: watchlist + 보유 종목 반영
    Coord->>Feed: 80ms UI 배치 flush 시작
    Coord->>Stream: connectAndStream()
    Stream->>WS: 연결 감독 루프 시작
    Coord->>Stream: execution / sector / reference / session streams
    Coord->>Stream: subscribe(symbols)
    WS->>WS: LOGIN 승인 후 초기 REG 구독
    WS-->>Coord: 틱·호가, 00/04, 0J, 0g, 0s
    Coord->>Engine: processIncomingTickWithMetrics(tick)
    Engine-->>Coord: signal + metrics
    Coord->>Feed: recordIncomingTick(tick, metrics)
    Feed-->>View: 80ms 배치 UI 반영, 약 1.5초 캔들 스냅샷 갱신
    Coord->>Scheduler: 0s 장 상태/사이드카 적용
```

현재 Kiwoom 경로는 주 시세 스트림을 먼저 연결한 뒤 보조 스트림을 만든다. 소켓 세션 초기화는 보조 continuation을 보존하고, 사용자가 완전히 종료할 때는 모두 종료한다. 실전 모드 워치독은 소비 태스크의 완료 세대와 취소 상태를 감시해 파이프라인을 재구성한다. 시뮬레이션은 기본 빈 0g/0s 스트림을 쓰므로 워치독 재복구를 비활성화한다.

### 3.3 자동 매수 의사결정·주문 흐름

```mermaid
sequenceDiagram
    participant Tick as MarketTickSnapshot
    participant Engine as BasketStrategyEngine
    participant Strategy as TradingStrategyProtocol
    participant Coord as AutoTradingCoordinator
    participant Orders as OrderExecutionOrchestrator
    participant Risk as TradeRiskGuardEvaluator
    participant State as TradingStateActor
    participant Executor as OrderExecutingProtocol
    participant Journal as TradingJournalAndAuditService

    Tick->>Engine: 틱 적용 + 컨텍스트/지표 계산
    Engine->>Strategy: evaluateEntry(context)
    Strategy-->>Engine: buy / sell / hold
    Engine-->>Coord: signal + metrics
    Coord->>Orders: executeAutoBuySignal(...)
    Orders->>Risk: 시장·뮤트·종목·0g·사이드카·급락·현금 검사
    Risk-->>Orders: allowed(quantity) / blocked(reason)
    Orders->>Risk: 거래소/NXT 주문 요청 검증
    Risk-->>Orders: OrderRequest / rejection
    Orders->>State: canExecuteOrder(symbol)
    Orders->>State: lockSymbol(symbol)
    Orders->>Executor: placeOrder(request)
    Executor-->>Orders: OrderResult
    Orders->>Journal: 로그·체결 기록·알림
    Orders->>State: unlock/update holdings
```

자동 매수 가드는 주문 가격, 뮤트, 종목 마스터 차단사유, 실시간 0g 제한/증거금 100%, 0s 매도 사이드카, 시장 급락 국면, 가용 예수금을 평가한다. NXT 사용 시 로컬 종목 마스터의 지원 여부도 확인한다. 자동 매도·수동 주문·일괄 청산은 동일 오케스트레이터에 모여 있다.

### 3.4 영속 데이터 모델

| 저장소 | 데이터 | 역할 |
|---|---|---|
| macOS Keychain | Kiwoom 인증정보, KASI API Key | 민감 인증정보 저장 |
| `StrategyPresetsV2.store` | 전략 프리셋, 바스켓 그룹/항목, 시스템 설정 JSON, 종목 마스터 및 동기화 메타 | 앱 설정·검색 메타데이터 지속화 |
| `KRXHolidaysV2.store` | 휴장일, 특별 거래일/시각 | 스케줄러 및 지수 조회의 영업일 판정 |
| `TradingAuditLogsV1.store` | 주문·체결·오류·핵심 경고 감사 이벤트 | 최근 로그 복구 및 30일 보관 |
| Documents CSV | 실전/시뮬레이션 체결 내역 | 매매 일지 내보내기 및 과거 성과 복구 |
| 프로세스 메모리 | 현재 세션 로그(최대 500), 현재 실행 체결 목록, 실시간 지표/캔들 | 화면 및 실행 중 상태 |

거래 내역 전체가 SwiftData에 저장되는 구조는 아니다. 감사 로그는 핵심 이벤트만 저장하고, 실행 중 체결 목록은 별도 CSV 내보내기 경로를 가진다. 바스켓 그룹/프리셋/종목 마스터는 하나의 SwiftData 컨테이너에 정규화되어 있으며 휴장일·감사 로그는 별도 컨테이너다.

일반 진단 로그의 최소 수준은 시스템 설정의 **키움 API 서버 → 일반 진단 로그**에서 `TRACE`, `DEBUG`, `INFO`, `WARN`, `ERROR`, `CRITICAL` 중 선택한다. 기본값과 구버전 설정의 기본값은 `CRITICAL`이며, 저장 시 실행 중에도 적용된다. 기존 디버깅 스위치와 API 로깅 스위치 값은 더 이상 로그 수준을 제한하지 않는다. 화면에는 최근 500건까지 표시하고, 시스템 진단은 `os.Logger`에 기록한다. 시그널·매매 이벤트 유형은 심각도와 별도로 표시한다.

주문·체결 등 필수 감사 기록은 일반 수준 필터와 무관하게 화면과 기존 SwiftData 저장소에 기록한다. 감사 대기열은 최대 512건이며 포화 시 추가 기록이 저장되지 않고 화면과 시스템 로그에 오류가 표시된다. 저장 실패 또는 디스크 저장소 대신 메모리로 전환된 경우에도 오류를 알린다. 종료 시 대기 중인 감사 기록을 처리하되 기존 종료 제한시간을 넘으면 일부가 저장되지 않을 수 있다는 경고를 시스템 로그에 남긴다. 별도의 진단 로그 파일은 생성하지 않는다.

알려진 인증 헤더·토큰·키·계좌번호·주문번호 표기는 마스킹한다. 화면과 감사 기록에는 수량·가격·손익을 유지하며, 시스템 진단 로그에서는 숫자를 가린다. 사용자 선택에 따라 외부 오류 원문은 유지하므로 **알려지지 않은 형식의 민감정보는 마스킹되지 않을 수 있다**. 이전에 저장된 감사 데이터는 변경하지 않으며, 복원하여 표시할 때 알려진 형식만 마스킹한다.

### 3.5 모듈 책임 및 코드 추적

| 영역 | 책임과 주요 파일 |
|---|---|
| 진입점·의존성 조립 | [`KiwoomDayTraderApp.swift`](./KiwoomDayTrader/KiwoomDayTraderApp.swift), [`AppDependencyContainer.swift`](./KiwoomDayTrader/AppDependencyContainer.swift) |
| 대시보드·사용자 상태 | [`TradingDashboardView.swift`](./KiwoomDayTrader/TradingDashboardView.swift), [`TradingDashboardViewModel.swift`](./KiwoomDayTrader/TradingDashboardViewModel.swift), `DashboardHeaderBarView.swift`, `StrategyConfigSidebarView.swift`, `AccountHoldingsPanelView.swift` |
| 시세·전략 도메인 | [`BasketStrategyEngine.swift`](./KiwoomDayTrader/BasketStrategyEngine.swift), [`SymbolMarketContext.swift`](./KiwoomDayTrader/SymbolMarketContext.swift), `PriceDefenseMomentumStrategy.swift`, `VWAPBreakoutMomentumStrategy.swift`, `MovingAverageAngleRule.swift`, `TimeframeAngleRule.swift` |
| 거래 조율·정책 | [`AutoTradingCoordinator.swift`](./KiwoomDayTrader/AutoTradingCoordinator.swift), [`OrderExecutionOrchestrator.swift`](./KiwoomDayTrader/OrderExecutionOrchestrator.swift), [`TradeRiskGuardEvaluator.swift`](./KiwoomDayTrader/TradeRiskGuardEvaluator.swift), `DailyRiskGuard.swift`, `CashOrderGuard.swift`, `TradingStateActor.swift` |
| 피드·시장 상태 | [`MarketFeedBatchProcessor.swift`](./KiwoomDayTrader/MarketFeedBatchProcessor.swift), [`MarketScheduler.swift`](./KiwoomDayTrader/MarketScheduler.swift), `MarketOverviewIndexService.swift`, `KRXMarketHolidayCalendar.swift` |
| 네트워크 경계 | `MarketStreamProtocol.swift`, `OrderExecutingProtocol.swift`, `AccountQueryingProtocol.swift`, `AuthManagingProtocol.swift`, `RateLimitingProtocol.swift`, `MinuteChartQueryingProtocol.swift`, `StockInfoQueryingProtocol.swift` |
| Kiwoom 구현 | `KiwoomWebSocketClient.swift`, `KiwoomAuthManager.swift`, `KiwoomOrderClient.swift`, `KiwoomAccountClient.swift`, `KiwoomMinuteChartClient.swift`, `KiwoomStockInfoClient.swift`, `KiwoomStockListClient.swift` |
| 시뮬레이션 | `SimulatedMarketEnvironment.swift`, `SimulatedWebSocketClient.swift`, `SimulatedOrderClient.swift`, `SimulatedAccountClient.swift` |
| 설정·영속화·내보내기 | `StrategyPresetStore.swift`, `SystemRuntimeSettings.swift`, `KeychainCredentialStore.swift`, `TradingAuditLogStore.swift`, `TradeJournalExporter.swift`, `AppConfigurationBackupService.swift`, `KRXHolidayModel.swift` |
| 화면 | `LiveSymbolMetricsPanelView.swift`, `CandlestickChartView.swift`, `MarketOverviewSidebarView.swift`, `TradingLogViewerView.swift`, `TradeJournalViewerView.swift`, `ApiSettingsSheetView.swift`, `SystemSettingsSheetView.swift`, `KRXHolidayManagerSheetView.swift`, `UserGuideSheetView.swift` 등 |

## 4. 설계 평가 및 검증 우선순위

### 강점

1. REST/시장 스트림/주문/계좌/인증/속도 제한에 프로토콜 경계를 두어 시뮬레이터와 실전 어댑터를 교체할 수 있다.
2. 네트워크 및 주문 상태의 일부를 `actor`로 격리하고, UI 상태는 `@MainActor`에서 관리한다.
3. 시세 입력, 전략 평가, 주문 정책, 감사/CSV 책임을 별도 타입으로 구분하려는 방향이 코드에 반영되어 있다.
4. 실시간 이벤트와 REST 초기화/워밍업을 병행하며, 바스켓 변경·NXT 코드·정규장/연장 세션을 명시적으로 처리한다.

### 우선 검증할 위험

| 우선도 | 관찰된 사실 | 영향 / 권장 검증 |
|---|---|---|
| 높음 | `canExecuteOrder()`와 `lockSymbol()`이 별도 actor 호출이다. 수동 주문 경로는 `canExecuteOrder()` 검사 없이 잠금을 설정한다. | 호출 간 actor 재진입 시 같은 종목의 주문이 중복 통과할 수 있다. 검사와 예약을 원자적 단일 actor 메서드로 만들고 자동·수동 경로 모두 공유하는 설계를 검토한다. |
| 높음 | `KiwoomOrderClient.placeOrder`는 API 성공 시 요청 수량/가격을 `executedQuantity`/`executedPrice`로 반환한다. 오케스트레이터는 성공 응답 직후 체결 레코드·포지션 업데이트를 수행하며, 실제 00/04 통보도 별도로 처리한다. | API 응답이 “주문 접수”이고 “체결”과 다르다면 미체결 지정가 주문을 체결로 오인할 수 있다. 키움 API 계약과 부분체결/거부/취소 시나리오를 확인하고 주문 상태와 체결 상태 모델을 분리해야 한다. |
| 높음 | `AppPersistentSwiftDataStore`와 감사 저장소의 읽기/쓰기 다수가 `try?`로 오류를 무시하며, 컨테이너 생성 실패 대체 경로는 `try!`를 사용한다. | 저장 실패가 사용자에게 성공처럼 보이거나 앱 시작 실패로 이어질 수 있다. 중요 설정·바스켓·감사 저장의 실패 정책과 오류 표면화를 정한다. |
| 중간 | `AutoTradingCoordinator`는 612행이고 `OrderExecutionOrchestrator`는 636행이다. 오케스트레이터는 주문·계좌·P&L·실행 기록·동기화를 한데 가진다. | 책임 추출은 진행됐지만 coordinator 경량화/단일 책임 분리는 목표 수준에 미달한다. 추가 분리는 실제 변경 빈도와 테스트 경계에 근거해 결정한다. |
| 중간 | 시뮬레이션 여부를 `minuteChartClient == nil`로 추론한다. | 부수 의존성의 유무가 환경 모드를 결정한다. 향후 클라이언트 조합이 달라지면 잘못 분기할 수 있어 명시적인 모드 값 전달이 더 안정적이다. |
| 중간 | 코드 주석·UI의 “바스켓별 1:1 전담 프리셋” 설명과 달리 SwiftData는 프리셋 하나가 여러 그룹에 연결되는 관계를 허용한다. | 공유 허용이 의도인지 확인하고, 의도에 맞게 데이터 제약 또는 설명을 정합화한다. |
| 중간 | 단위 테스트에는 스트림 완료 추적 테스트 2개와 빈 예시가 있고, UI 테스트는 앱 실행/성능 템플릿 중심이다. | 주문 동시성, fill-notice 동기화, 리스크 정책, 파서, 영속화/마이그레이션의 자동 회귀 검증은 제한적이다. |

### 추가 개선 방향 (코드 변경 제안이 아님)

1. 주문 수명주기를 `요청됨 → 접수됨 → 부분체결/체결/거부/취소` 상태 모델로 명시하고, 체결 이벤트를 손익/일지의 기준 사실로 삼을지 결정한다.
2. 종목별 주문 예약을 원자적 `reserveIfAvailable`/`release` 형태로 모델링한다.
3. 자동매매 흐름을 경계 테스트로 고정한다: 가드 통과/차단, NXT 불가, 중복 주문, REST 접수 후 00/04 도착, 부분체결, 긴급정지.
4. Coordinator와 주문 오케스트레이터의 현재 역할·의존 수를 측정한 뒤 주문 정책 평가, 주문 상태/계좌 반영, 체결기록 중 변경 이유가 다른 책임만 추가 분리한다.
5. 시뮬레이션의 랜덤 틱 생성은 실거래와 동일한 입력/출력 포트 테스트에는 유용하지만 결정적 백테스트와 다르다. 재현성이 필요한 경우 시드/시나리오 입력 모델을 별도로 둔다.

## 5. 근거와 한계

- Xcode 프로젝트는 macOS 앱 및 단위/UI 테스트 타깃으로 구성되어 있고, 프로젝트 설정은 Swift 5.0 언어 모드와 macOS 26.5 배포 타깃을 표시한다.
- 생산 Swift 파일 97개와 테스트 Swift 파일 3개를 목록화하고, 조립·핵심 런타임·전략·주요 저장소·테스트 흐름을 확인했다. 이 문서는 모든 SwiftUI 표시 코드를 줄 단위로 해설하는 API 레퍼런스가 아니라 **구현 기반의 아키텍처 역공학 모델**이다.
- 현재 작업 트리에는 분석 전에 존재하던 소스 변경이 여러 개 있었다. 본 문서는 그 작업 트리의 구현을 기준으로 기술하며 해당 변경을 수정하거나 되돌리지 않았다.
- Kiwoom/KASI/외부 시세 공급자의 실제 응답 의미·약관·운영 보장은 네트워크 실증이나 공식 명세 대조 없이는 확정할 수 없다. 특히 “주문 성공”의 체결 의미는 별도 확인 대상이다.
- 본 산출물 작성 중 제품 코드와 설정은 변경하지 않았다. 문서 생성 자체에 대해 빌드/테스트는 실행하지 않았다.

## 6. 현재까지의 발견된 문제점 및 보강 검토대상은 아래와 같다.

- 2026-12-30 08:09:34, 바스켓에 종목을 추가 후 실시간시세 수신이 멈춤
- 2026-12-30 08:10:26, 호가창 정보가 MTS와 상이함(현재가, 체결내역, 체결 틱정보 및 틱 빈도, 매수호가잔략, 매도호가잔략, 매도총잔량, 매수총잔량 등)
- 17:35분경 애프터마켓에서 종목코드에 _AL접미사(SOR모드)를 붙여 요청하더라도 KRX 데이터만 응답받는다. Bruno에서도 확인했다.


## 7. copilot과 대화하면서 기록

1. 질문 : 현재 앱은 통합(SOR)으로 설정할 경우 어떤 로직 변화가 일어나나요?
2. 답변

통합 모드 관련 설정과 실제 분기 로직을 README 기준으로 확인하겠습니다.

Search for `통합|SOR|집?합|합산|집계`

Read , lines 1 to 372
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\README.md",
  "view_range": [
    1,
    372
  ]
}

Search for `SOR|_AL|exchangeOption|거래소|NXT`

Search for `통합|SOR|_AL`

Find files matching `**/*Exchange*.swift`

Read 
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\KiwoomDayTrader\\TradingExchangeOption.swift"
}

Read , lines 390 to 410
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\KiwoomDayTrader\\KiwoomWebSocketClient.swift",
  "view_range": [
    390,
    410
  ]
}

Read , lines 68 to 82
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\KiwoomDayTrader\\KiwoomMinuteChartClient.swift",
  "view_range": [
    68,
    82
  ]
}

Read , lines 52 to 68
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\KiwoomDayTrader\\KiwoomStockInfoClient.swift",
  "view_range": [
    52,
    68
  ]
}

Read , lines 48 to 58
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\KiwoomDayTrader\\KiwoomAccountClient.swift",
  "view_range": [
    48,
    58
  ]
}

Read , lines 394 to 430
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\KiwoomDayTrader\\KiwoomWebSocketClient.swift",
  "view_range": [
    394,
    430
  ]
}

Search for `kiwoomExchangeParam|exchangeOption|nxtEnable|_AL|SOR`

Search for `exchange:|exchangeOption|effectiveRoundTripCostRate|SOR`

Search for `formatChartSymbol`

Read , lines 13 to 38
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\KiwoomDayTrader\\TradeCostCalculator.swift",
  "view_range": [
    13,
    38
  ]
}

Read , lines 52 to 105
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\KiwoomDayTrader\\KiwoomOrderClient.swift",
  "view_range": [
    52,
    105
  ]
}

Read , lines 130 to 175
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\KiwoomDayTrader\\KiwoomOrderClient.swift",
  "view_range": [
    130,
    175
  ]
}

Read , lines 352 to 372
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\README.md",
  "view_range": [
    352,
    372
  ]
}

주문·시세·계좌·비용 계산 경로가 서로 다른 처리 규칙을 쓰는지 추가로 확인해 전체 영향 범위를 정리하겠습니다.

Search for `exchangeOption ==|case \.sor|\.sor|NXTEnabled|nxtEnable`

Search for `exchangeOption`

Search for `isNXTEnabled|nxtEnable`

Read , lines 100 to 145
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\KiwoomDayTrader\\TradeRiskGuardEvaluator.swift",
  "view_range": [
    100,
    145
  ]
}

Read , lines 338 to 355
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\KiwoomDayTrader\\MarketScheduler.swift",
  "view_range": [
    338,
    355
  ]
}

Read , lines 650 to 730
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\KiwoomDayTrader\\SystemSettingsSheetView.swift",
  "view_range": [
    650,
    730
  ]
}

Read , lines 306 to 320
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\KiwoomDayTrader\\DashboardHeaderBarView.swift",
  "view_range": [
    306,
    320
  ]
}

Search for `SOR \(최선집행\)|TradingExchangeOption|exchangeOption`

Read , lines 289 to 304
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\KiwoomDayTrader\\SystemSettingsSheetView.swift",
  "view_range": [
    289,
    304
  ]
}

핵심 차이는 확인됐습니다. 최종 답변에서는 실제 분기와 현재 구현상 주의점을 분리해 설명하겠습니다.

Search for `exchangeOption:|isNXTExtendedSession|forceLimitOrder|symbol:`

Read , lines 1 to 40
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\KiwoomDayTrader\\OrderRequest.swift",
  "view_range": [
    1,
    40
  ]
}

Read , lines 211 to 240
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\KiwoomDayTrader\\SystemSettingsSheetView.swift",
  "view_range": [
    211,
    240
  ]
}

Read , lines 120 to 135
Completed with input: {
  "path": "C:\\Users\\zion6\\OneDrive\\Documents\\bruno\\KiwoomDayTrader\\KiwoomDayTrader\\MarketScheduler.swift",
  "view_range": [
    120,
    135
  ]
}

## 결론

통합(SOR)을 선택하면 앱이 **실제 거래소를 직접 분기하는 방식이 아니라**, 키움 API에 `dmst_stex_tp = "SOR"`로 전달하여 **키움의 최선집행 라우팅을 사용**합니다.

아울러 로컬 종목 마스터의 `nxtEnable == "Y"`를 기준으로 통합 대상 종목에 `_AL` 접미사를 붙입니다.

## 로직 변화

- **주문 요청**
  - 매수·매도·정정·취소에 모두 `SOR` 거래소 구분을 전달합니다.
  - 예: 주문 API의 `dmst_stex_tp: "SOR"`  
    → `KiwoomOrderClient.swift`
  - 실제 어느 시장(KRX 또는 NXT)으로 체결될지는 키움 SOR이 결정합니다.

- **실시간 시세**
  - NXT 지원 종목은 실시간 시세 종목코드를 `005930_AL` 형식으로 구독합니다.
  - 미지원 종목은 원래 종목코드(`005930`)를 그대로 사용합니다.
  - → `KiwoomWebSocketClient.swift`

- **분봉 및 주식 호가**
  - 분봉 조회와 주식 호가/체결 조회에서도 NXT 지원 종목은 `_AL`을 붙입니다.
  - 미지원 종목은 접미사 없이 조회합니다.
  - → `KiwoomMinuteChartClient.swift`
  - → `KiwoomStockInfoClient.swift`

- **프리마켓·애프터마켓**
  - SOR 모드에서도 NXT 프리마켓 설정을 사용할 수 있습니다.
  - 프리마켓 구간의 자동매수는 시장가가 아니라 최우선 호가 기반 지정가로 전환될 수 있습니다.
  - → `SystemSettingsSheetView.swift`
  - → `MarketScheduler.swift`

- **거래비용 추정**
  - SOR에서는 KRX 요율과 NXT 요율 중 더 낮은 요율을 선택해 추정 왕복 비용을 계산합니다.
  - 실제 체결 시장에 따른 비용이 아니라 **최저 비용 추정치**입니다.
  - → `TradeCostCalculator.swift`

- **계좌 조회**
  - 계좌평가 API는 SOR 모드에서도 내부적으로 `KRX` 조회 파라미터를 사용합니다.
  - → `TradingExchangeOption.swift`
  - → `KiwoomAccountClient.swift`

## 구현상 주의점

- SOR 모드의 NXT 지원 종목 가드가 완전하지 않습니다.
  - 현재 매수 차단 가드는 `거래소가 NXT 또는 연장 세션인 경우`에만 동작합니다.
  - 일반 정규장에서 SOR를 선택해도 NXT 미지원 종목 차단은 적용되지 않습니다.
  - → `TradeRiskGuardEvaluator.swift`

- 애프터마켓에서 `_AL`을 붙여 조회해도 실제로는 KRX 데이터만 수신된 사례가 확인됐습니다.
  - → `README.md`

따라서 현재 구현의 SOR는 **키움 API에 통합 주문을 요청하고 통합 시세 종목코드를 우선 사용하는 모드**이며, 앱 내부가 직접 가장 유리한 거래소를 계산해 분할 주문하는 구조는 아닙니다.

질문: bruno로 확인한 바에 따르면 boby json에는 그냥 6자리 종목코드를 넣고 url의 query pamameter에 통합 SOR(종목코드_AL)을(예를 들면 url/stk_cd=005630_AL)을 하면 NXT+KRX 합산정보가 나옵니다. 앱 알고리즘에는 구현되지 않았네요
답변:
맞습니다. 현재 앱의 `ka10004` 구현은 Bruno에서 확인된 방식과 다릅니다.

## 현재 앱

- JSON 바디: `"stk_cd": "005930_AL"`
- URL: `/api/dostk/mrkcond`
- `_AL` 접미사가 바디에만 전달됨

## Bruno에서 확인된 방식

- URL query parameter:
  ```text
  /api/dostk/mrkcond?stk_cd=005930_AL
  ```
- JSON 바디:
  ```json
  {
    "stk_cd": "005930"
  }
  ```

현재 구현은 별도 바꾸지 않고 `_AL`을 응답 종목 식별자로 사용한 형태라, 통합 호가 대신 KRX 또는 불완전한 정보만 받을 가능성이 있습니다.

## 필요한 수정 방향

현재 `fetchOrderBookSnapshot`의 요청 구성을 다음과 같이 분리해야 합니다.

```swift
let resolved = await resolveExchangeQualifiedSymbol(symbol)
let cleanSymbol = resolved.clean
let apiSymbol = resolved.apiSymbol
```

`ka10004` 호출 시:

```swift
var components = URLComponents(
    url: baseURL + "/api/dostk/mrkcond",
    resolvingAgainstBaseURL: false
)!

components.queryItems = [
    URLQueryItem(name: "stk_cd", value: apiSymbol)
]

var req = URLRequest(url: components.url!)
req.httpMethod = "POST"
req.setValue("application/json;charset=UTF-8",
             forHTTPHeaderField: "Content-Type")
req.setValue("Bearer \(token)",
             forHTTPHeaderField: "authorization")
req.setValue("ka10004", forHTTPHeaderField: "api-id")
req.setValue("N", forHTTPHeaderField: "cont-yn")
req.setValue("", forHTTPHeaderField: "next-key")

req.httpBody = try? JSONSerialization.data(
    withJSONObject: ["stk_cd": cleanSymbol]
)
```

즉:

- `cleanSymbol`: 바디의 기본 6자리 종목코드
- `apiSymbol`: URL의 `_AL` 또는 `_NX` 통합 종목코드
- SOR에서는 `?stk_cd=005930_AL`, 바디는 `{"stk_cd":"005930"}`
- NXT에서는 `?stk_cd=005930_NX`, 바디는 `{"stk_cd":"005930"}`
- KRX에서는 query와 바디 모두 `005930`

또한 현재 장중 호출 생략 로직도 확인이 필요합니다.

```swift
평일 08:00~20:00이면 ka10004 호출 생략
```

이 시간대에는 `0D`가 통합 호가를 제공할 수 있으므로, Bruno로 확인한 query parameter 방식은 주로 장외 호가 복원용 `ka10004` 호출에 적용되지만 실시간 모드의 `0D` 처리와도 통합 규칙을 맞춰야 합니다.

핵심은 명확합니다. 현재 앱에는 `_AL`의 통합 SOR를 `URL query parameter`와 `JSON 바디의 6자리 코드`로 분리해서 전달하는 로직이 구현되지 않았습니다.
