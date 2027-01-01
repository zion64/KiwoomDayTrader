# 변경 히스토리 (Changelog)

## 2026-12-31

### 1. 실시간 시세(WebSocket) 안정화 및 통신 최적화
- **실시간 업종지수(`0J`) 우선 처리 및 중복 REST 폴링 생략** (`MarketOverviewIndexService.swift`)
  - 최근 45초 이내 실시간 WebSocket `0J`(코스피 `001` · 코스닥 `101` · 코스피200 `201`) 수신 여부를 판별하는 `isWebSocketTickFresh(for:at:)` 추가
  - 정규장 및 동시호가 구간에서 실시간 `0J` 패킷이 유입 중일 때는 `ka20001` 중복 REST 폴링을 생략하고, 미수신 시에만 폴백 조회 수행
- **바스켓 종목 추가 시 기존 실시간 시세 멈춤 현상 해결** (`KiwoomWebSocketClient.swift`)
  - 종목 추가 시 기존 `grp_no: "1"`을 덮어쓰지 않고 신규 그룹 번호(`grp_no: "2"`, `"3"`, ...)를 할당해 `refresh: "1"`로 격리 증분 구독하도록 개선
  - `itemToGroupNumberMap`으로 각 종목이 등록된 그룹 번호를 추적해 `REMOVE` 시에도 원래 등록된 그룹에서 정확히 해지
  - 첫 `0B` 체결 수신 전에도 `0D` 호가잔량 패킷의 최우선 호가 기준으로 10호가 스냅샷을 즉시 방출하도록 보완
- **업종지수(`0J`) 구독 항목 공식 표준화** (`KiwoomWebSocketClient.swift`)
  - 추측성 4자리 코드(`0001`/`0101`/`0201`)를 제거하고 키움 REST WebSocket 공식 3자리 표준 업종코드(`001`, `101`, `201`)만 구독하도록 정리

### 2. JSON 기반 동적 1:N 엔드포인트 관리 및 `KiwoomConfig` 캡슐화
- **공식 가이드 기반 21개 카테고리(242개 전 항목) 마스터 데이터 구축** (`KiwoomConfig.swift`)
  - `KiwoomEndpointStore`(`KiwoomEndpoints.json`)를 도입하여 `[1개 엔드포인트 : N개 TR]` 및 `[1개 TR은 오직 1개 엔드포인트에만 소속]` 무결성 규칙 구현
  - OAuth 인증(`/oauth2/token`, `/oauth2/revoke`), 국내주식 18개 카테고리(`/api/dostk/...`), 실시간시세·조건검색(`/api/websocket`) 등 총 21개 카테고리 · 242개 국내 전 항목 마스터 세팅
  - 기존 디스크의 `KiwoomEndpoints.json` 로드 시 불필요 항목 제거 및 누락된 마스터 카테고리·TR 자동 병합 동기화 지원
- **`KiwoomConfig` 캡슐화 및 전 REST 클라이언트 URL 조립 일원화**
  - `KiwoomConfig`의 외부 공개 창구를 `getURL(_:isMockTrading:)` 및 `webSocketURL(isMockTrading:)` 2개로 단일화하고 내부 조립 헬퍼를 `private`으로 캡슐화
  - `KiwoomAuthManager`, `KiwoomOrderClient`, `KiwoomAccountClient`, `KiwoomStockInfoClient`, `KiwoomMinuteChartClient`, `KiwoomStockListClient`, `KiwoomStockMasterClient`, `MarketOverviewIndexService`의 접속 URL 생성을 `KiwoomConfig.getURL(_:isMockTrading:)` 단일 호출로 통일
- **시스템 환경설정 동적 엔드포인트·TR 관리 UI 구현** (`SystemSettingsSheetView.swift`)
  - 고정 5개 엔드포인트 입력 필드를 `KiwoomEndpoints.json` 동적 레코드 추가·수정·삭제 및 소속 TR 태그 관리 UI로 개편

### 3. OAuth 접근 토큰 수명주기 보안 강화
- **앱 정상 종료 및 인증 정보 변경 시 명시적 토큰 폐기(`au10002`) 구현** (`AuthManagingProtocol.swift`, `KiwoomAuthManager.swift`, `AppDependencyContainer.swift`, `KiwoomDayTraderApp.swift`)
  - `AuthManagingProtocol` 및 `KiwoomAuthManager`에 `/oauth2/revoke`(`au10002`) 폐기 요청 메서드 `revokeCurrentToken()` 추가
  - `NSApplicationDelegateAdaptor`를 통해 `applicationWillTerminate` 시점에 WebSocket 세션을 종료하고 보유 중인 OAuth 토큰을 서버에 명시적으로 폐기한 뒤 종료되도록 구현
  - API 인증키 교체(`applyNewCredentials`) 및 삭제(`clearSavedCredentials`) 시에도 기존 발급 토큰을 즉시 폐기하도록 연동

## 2027-01-01

### 1. 공식 키움 API 명세 변경 감시
- **앱 사용 TR의 요청·응답 명세 변경 감지** (`KiwoomAPISpecMonitor.swift`)
  - 키움증권 공식 GitHub 저장소의 기계 판독 API 명세 파일 변경 이력을 확인하고, 파일이 갱신된 경우에만 새 명세를 내려받아 비교
  - 앱에서 사용하는 13개 TR의 HTTP 메서드·경로와 요청/응답 헤더·필드의 이름, 타입, 필수 여부, 길이 변경을 감지
  - 최초 확인 시 기준선을 저장하고 이후 앱 시작 시 하루 한 번 확인하며, 확인 시각·기준선·검토 대기 변경 목록을 저장
  - 네트워크 또는 명세 오류를 상태에 표시하고, 실패를 변경 없음으로 처리하지 않도록 구현
- **시스템 설정 화면에 감시 상태 및 수동 확인 연결** (`SystemSettingsSheetView.swift`, `AppDependencyContainer.swift`, `KiwoomDayTraderApp.swift`)
  - 키움 API 설정 탭에서 마지막 확인 시각, 변경된 TR, 누락된 TR 및 오류 상태를 표시하고 수동 확인·변경 알림 확인 기능 추가
  - 감지 결과는 알림만 제공하며 API 설정이나 매매 로직은 자동으로 수정하지 않도록 구성
- **명세 비교 로직 테스트 추가** (`KiwoomDayTraderTests.swift`)
  - 앱 사용 TR 선별 및 요청·응답 필드 타입 변경 감지 테스트 추가
