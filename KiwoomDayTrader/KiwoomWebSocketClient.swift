// [KiwoomWebSocketClient.swift - 블럭 1/9]
// ============================================================================
// 파일명: KiwoomWebSocketClient.swift
// 설명: 키움 실시간 WebSocket(0B·0D·0g·00·04·0J·0s) 수신, REAL 전체 응답 본문 보존, 그룹 격리 증분 구독 및 서버 PING 반송 모듈
// 변경이력:
// 1. 2026-12-26 01:36, 키움 실시간 WebSocket(0B 체결 · 0D 10단계 호가잔량) 스트림 수신 및 10호가 파싱 구현
// 2. 2026-12-27 09:58, 실시간 주문체결(00) 및 잔고(04) 통보 구독·파싱 및 executionNoticeStream() 추가
// 3. 2026-12-27 10:52, 코스피(001)·코스닥(101)·코스피200(201) 실시간 업종지수(0J) 구독·파싱 및 sectorIndexStream() 추가
// 4. 2026-12-27 17:05, 정기 단절 시간 스마트 대기, 지수 백오프 재연결·재구독(REG) 및 200종목 한도 가드 추가
// 5. 2026-12-28 08:13, NXT 및 SOR 거래소 선택 시 프리마켓·정규장·애프터마켓 전 구간 실시간 수신을 위한 _NX/_AL 통합 심볼 구독 적용
// 6. 2026-12-28 08:42, 0D 호가잔량 수신 즉시 10호가 스냅샷 방출(volume: 0) 및 unbounded 스트림 버퍼 적용
// 7. 2026-12-28 15:02, 실시간 업종지수(0J) 업종코드(001/101/201) 및 전일대비기호(25) 음수 부호 보정 추가
// 8. 2026-12-29 08:50, 키움 서버 code:100013 방지를 위해 서버로부터 LOGIN 승인(return_code:0) 수신 직후에 REG 구독 전문을 전송하도록 순서 엄격 보장
// 9. 2026-12-29 09:05, 키움 실시간 주식종목정보(0g) 구독·파싱 및 symbolReferenceInfoStream() 연동 추가
// 10. 2026-12-29 17:22, 실시간 체결(0B) 패킷에서 당일 공식 시가(FID 16)·고가(FID 17)·저가(FID 18) 파싱 추가
// 11. 2026-12-29 18:59, 키움 실시간 장시작시간(0s: 장운영구분 215 · 체결시간 20 · 장시작예상잔여시간 214) 구독·파싱 및 marketSessionNoticeStream() 추가
// 12. 2026-12-29 20:06, 야간·장외 60초 주기 sendPing 헬스체크 및 LOGIN 오류 시 토큰 강제 재발급 추가
// 13. 2026-12-29 20:31, connectAndStream() 호출 시 보조 스트림 continuation 보존을 위한 resetSocketSessionOnly() 분리 적용
// 14. 2026-12-30 00:52, 월~토 06:50~06:55 정기 점검 구간 추가 및 07:50~07:55 점검 직후 프리마켓 개장 전 선제적 신규 토큰 발급 재연결 적용
// 15. 2026-12-31 11:42, 정상 연결을 스스로 끊던 35초 무수신 강제 종료 제거 — 서버 PING 수신 시 원문 그대로 반송(Echo)하여 무중단 유지
// 16. 2026-12-31 12:15, Swift 6 비동기 컨텍스트 호환을 위해 NSLock을 OSAllocatedUnfairLock.withLock으로 교체
// 17. 2026-12-31 13:25, 바스켓 종목 추가 시 기존 grp_no:"1" 덮어쓰기(시세 멈춤) 방지를 위해 신규 그룹 번호(grp_no: 2, 3...) 격리 증분 구독 적용
// 18. 2026-12-31 14:33, 추측성 4자리 업종코드 제거 및 키움 공식 3자리 표준 업종코드(001/101/201)만 구독하도록 정리
// 19. 2026-12-31 22:08, 공식 WebSocket 스펙 외 비공식 폴백 키(950, 27/28) 및 구버전 A 접두사 추정 제거 + 바스켓 삭제 시 종목 캐시 즉시 해제
// 20. 2027-01-01 19:03, REAL 응답 본문 전체를 메모리 구조체로 전달하고 FID 951을 예수금으로 오인하지 않도록 수정
// 21. 2027-01-02 19:17, Copilot - 실시간 FID 명칭·설명을 표시 전용 진단 로그에 추가
// ============================================================================

import Foundation
import os

/// 키움 REST WebSocket 실시간 시세·10호가·주식종목정보(0g)·주문체결통보·업종지수·장시작시간(0s) 24시간 무중단 수신 클라이언트 액터
actor KiwoomWebSocketClient: MarketStreamProtocol {
    typealias WebSocketLogCallback = @Sendable (_ symbol: String?, _ message: String, _ isError: Bool) -> Void
    
    private let isMockTrading: Bool
    private let authManager: AuthManagingProtocol
    private var webSocketTask: URLSessionWebSocketTask?
    private var supervisorTask: Task<Void, Never>?
    private var continuation: AsyncStream<MarketTickSnapshot>.Continuation?
    private var noticeContinuation: AsyncStream<OrderExecutionNotice>.Continuation?
    private var sectorContinuation: AsyncStream<SectorIndexTick>.Continuation?
    private var referenceInfoContinuation: AsyncStream<SymbolReferenceInfoTick>.Continuation?
    private var sessionNoticeContinuation: AsyncStream<MarketSessionNotice>.Continuation?
    private var logCallback: WebSocketLogCallback?
    
    private var shouldMaintainConnection: Bool = false
    private var isSocketOpen: Bool = false
    private var isLoginAuthenticated: Bool = false
    private var shouldForceTokenRefreshOnNextConnect: Bool = false
    private var subscribedSymbols: [String] = .init()
    private var itemToGroupNumberMap: [String: String] = .init()
    private var nextSubscriptionGroupNumber: Int = 2
    private var lastMessageTimestamp: Date = Date()
    private var lastPingSentTimestamp: Date = Date()
    
    private let seoulTimeZone = TimeZone(identifier: "Asia/Seoul")!
    private let maxSessionSymbolLimit: Int = 195
    
    private var lastPriceMap: [String: Int] = .init()
    private var lastTradeBuySideMap: [String: Bool] = .init()
    private var bestAskMap: [String: Int] = .init()
    private var bestBidMap: [String: Int] = .init()
    private var totalAskVolMap: [String: Int] = .init()
    private var totalBidVolMap: [String: Int] = .init()
    private var askLevelsMap: [String: [OrderBookLevel]] = .init()
    private var bidLevelsMap: [String: [OrderBookLevel]] = .init()
    private var intradayOpenMap: [String: Int] = .init()
    private var intradayHighMap: [String: Int] = .init()
    private var intradayLowMap: [String: Int] = .init()
    private var loggedRealtimeFieldDescriptions: [String: String] = .init()
    // [KiwoomWebSocketClient.swift - 블럭 2/9]
    /// 모의/실전 여부와 인증 관리자를 주입받아 WebSocket 클라이언트를 초기화하는 생성자
    init(isMockTrading: Bool, authManager: AuthManagingProtocol) {
        self.isMockTrading = isMockTrading
        self.authManager = authManager
    }
    
    /// WebSocket 연결·로그인·구독·해지·재연결 이벤트를 실시간 시스템 로그로 전달하기 위한 콜백 등록 메서드
    func setWebSocketLogCallback(_ callback: WebSocketLogCallback?) {
        self.logCallback = callback
    }
    
    /// 등록된 시스템 로그 콜백으로 WebSocket 수명주기 메시지를 전송하는 헬퍼 메서드
    private func emitSocketLog(_ message: String, symbol: String? = nil, isError: Bool = false) {
        logCallback?(symbol, message, isError)
    }
    
    /// 실시간 주문체결(00) 및 잔고(04) 통보 스트림을 반환하는 메서드
    func executionNoticeStream() async -> AsyncStream<OrderExecutionNotice> {
        noticeContinuation?.finish()
        let (stream, cont) = AsyncStream<OrderExecutionNotice>.makeStream(bufferingPolicy: .unbounded)
        self.noticeContinuation = cont
        return stream
    }
    
    /// 실시간 업종지수(0J: 코스피 001 · 코스닥 101 · 코스피200 201) 스트림을 반환하는 메서드
    func sectorIndexStream() async -> AsyncStream<SectorIndexTick> {
        sectorContinuation?.finish()
        let (stream, cont) = AsyncStream<SectorIndexTick>.makeStream(bufferingPolicy: .unbounded)
        self.sectorContinuation = cont
        return stream
    }
    
    /// 실시간 주식종목정보(0g: 기준가 307 · 상하한가 · 증거금율 · 종목정보) 스트림을 반환하는 메서드
    func symbolReferenceInfoStream() async -> AsyncStream<SymbolReferenceInfoTick> {
        referenceInfoContinuation?.finish()
        let (stream, cont) = AsyncStream<SymbolReferenceInfoTick>.makeStream(bufferingPolicy: .unbounded)
        self.referenceInfoContinuation = cont
        return stream
    }
    
    /// 실시간 장시작시간(0s: 장운영구분 215 · 체결시간 20 · 장시작예상잔여시간 214) 스트림을 반환하는 메서드
    func marketSessionNoticeStream() async -> AsyncStream<MarketSessionNotice> {
        sessionNoticeContinuation?.finish()
        let (stream, cont) = AsyncStream<MarketSessionNotice>.makeStream(bufferingPolicy: .unbounded)
        self.sessionNoticeContinuation = cont
        return stream
    }
    // [KiwoomWebSocketClient.swift - 블럭 3/9]
    /// WebSocket 자동 재연결·재구독 감독 루프를 시작하고 보조 스트림 보존 상태로 무손실 실시간 틱 스트림을 반환하는 메서드
    func connectAndStream() async -> AsyncStream<MarketTickSnapshot> {
        resetSocketSessionOnly()
        
        let (stream, cont) = AsyncStream<MarketTickSnapshot>.makeStream(bufferingPolicy: .unbounded)
        self.continuation = cont
        self.shouldMaintainConnection = true
        self.shouldForceTokenRefreshOnNextConnect = false
        
        self.supervisorTask = Task { [weak self] in
            await self?.runConnectionSupervisorLoop()
        }
        
        return stream
    }
    
    /// 보조 스트림(00/04·0J·0g·0s) continuation은 유지한 채 기존 소켓 태스크와 주 스트림만 안전하게 초기화하는 내부 헬퍼 메서드
    private func resetSocketSessionOnly() {
        shouldMaintainConnection = false
        isSocketOpen = false
        isLoginAuthenticated = false
        itemToGroupNumberMap.removeAll()
        nextSubscriptionGroupNumber = 2
        supervisorTask?.cancel()
        supervisorTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        continuation?.finish()
        continuation = nil
    }
    
    /// 관심종목 변경 시 최초 등록(grp_no:"1", refresh:"0") 이후에는 신규 그룹 번호(grp_no:"2","3"...)로 추가분만 등록하고 제거분만 REMOVE 하는 메서드
    func subscribe(symbols: [String]) async throws {
        let uniqueTrimmed = Array(
            NSOrderedSet(
                array: symbols
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            )
        ).compactMap { $0 as? String }
        
        let cappedSymbols = Array(uniqueTrimmed.prefix(maxSessionSymbolLimit))
        self.subscribedSymbols = cappedSymbols
        
        guard let task = webSocketTask, isSocketOpen, isLoginAuthenticated else { return }
        if itemToGroupNumberMap.isEmpty {
            try await sendInitialGroupSubscription(symbols: cappedSymbols, on: task)
        } else {
            try await sendIncrementalGroupDelta(symbols: cappedSymbols, on: task)
        }
    }
    
    /// 사용자가 연결 종료를 요청할 때 자동 재연결 감독 루프, 소켓 및 모든 주·보조 스트림을 완전히 종료하는 메서드
    func disconnect() async {
        let wasOpen = isSocketOpen || shouldMaintainConnection
        resetSocketSessionOnly()
        noticeContinuation?.finish()
        noticeContinuation = nil
        sectorContinuation?.finish()
        sectorContinuation = nil
        referenceInfoContinuation?.finish()
        referenceInfoContinuation = nil
        sessionNoticeContinuation?.finish()
        sessionNoticeContinuation = nil
        if wasOpen {
            emitSocketLog("🔌 [WS 연결 종료] 실시간 WebSocket 세션 정상 종료됨")
        }
    }
    // [KiwoomWebSocketClient.swift - 블럭 4/9]
    /// 정기 단절 시간(06:50~06:55, 07:50~07:55, 일 05:00~05:15) 스마트 대기, 지수 백오프 재접속 및 07:55 선제 토큰 갱신 감독 루프
    private func runConnectionSupervisorLoop() async {
        var backoffSeconds: Double = 1.0
        
        while shouldMaintainConnection && !Task.isCancelled {
            if let maintenance = remainingMaintenanceWindow(at: Date()), maintenance.remainingSeconds > 0 {
                emitSocketLog("⏳ [WS 정기점검 대기] " + maintenance.label + " - " + String(Int(maintenance.remainingSeconds)) + "초 후 자동 재연결")
                try? await Task.sleep(nanoseconds: UInt64(maintenance.remainingSeconds * 1_000_000_000))
                if maintenance.shouldRefreshTokenAfterWindow {
                    shouldForceTokenRefreshOnNextConnect = true
                }
                backoffSeconds = 1.0
                continue
            }
            
            let resolvedToken: String?
            if shouldForceTokenRefreshOnNextConnect {
                shouldForceTokenRefreshOnNextConnect = false
                emitSocketLog("🔄 [WS 토큰 선제 갱신] 일일 장 시작 전(또는 LOGIN 거절) 신규 OAuth 토큰 발급 시도")
                resolvedToken = try? await authManager.invalidateAndRefreshToken()
            } else {
                resolvedToken = try? await authManager.getValidToken()
            }
            
            guard let token = resolvedToken,
                  let url = URL(string: KiwoomConfig.webSocketURL(isMockTrading: isMockTrading)) else {
                emitSocketLog("⚠️ [WS 토큰/URL 오류] 유효한 토큰을 확보하지 못해 " + String(Int(backoffSeconds)) + "초 후 재시도", isError: true)
                try? await Task.sleep(nanoseconds: UInt64(backoffSeconds * 1_000_000_000))
                backoffSeconds = min(backoffSeconds * 2.0, 30.0)
                continue
            }
            
            let modeLabel = isMockTrading ? "모의투자" : "실전투자"
            emitSocketLog("🌐 [WS 연결 시도] " + url.absoluteString + " (" + modeLabel + ")")
            
            var request = URLRequest(url: url)
            request.setValue("Bearer " + token, forHTTPHeaderField: "authorization")
            
            let task = URLSession.shared.webSocketTask(with: request)
            self.webSocketTask = task
            task.resume()
            self.isSocketOpen = true
            self.isLoginAuthenticated = false
            self.itemToGroupNumberMap.removeAll()
            self.nextSubscriptionGroupNumber = 2
            self.lastMessageTimestamp = Date()
            self.lastPingSentTimestamp = Date()
            
            do {
                try await sendJSON(["trnm": "LOGIN", "token": token], on: task)
                emitSocketLog("🔑 [WS LOGIN 패킷 전송] 서버 인증 승인 대기중...")
                
                backoffSeconds = 1.0
                await runReceiveAndWatchdogLoop(task: task)
            } catch {
                emitSocketLog("❌ [WS 송신 오류] " + error.localizedDescription, isError: true)
            }
            
            isSocketOpen = false
            isLoginAuthenticated = false
            itemToGroupNumberMap.removeAll()
            nextSubscriptionGroupNumber = 2
            task.cancel(with: .goingAway, reason: nil)
            if self.webSocketTask === task {
                self.webSocketTask = nil
            }
            
            guard shouldMaintainConnection && !Task.isCancelled else { break }
            
            if let maintenance = remainingMaintenanceWindow(at: Date()), maintenance.remainingSeconds > 0 {
                try? await Task.sleep(nanoseconds: UInt64(maintenance.remainingSeconds * 1_000_000_000))
                if maintenance.shouldRefreshTokenAfterWindow {
                    shouldForceTokenRefreshOnNextConnect = true
                }
                backoffSeconds = 1.0
            } else {
                emitSocketLog("🔄 [WS 재연결 대기] 연결 단절 감지 - " + String(Int(backoffSeconds)) + "초 후 자동 재접속 및 재구독")
                try? await Task.sleep(nanoseconds: UInt64(backoffSeconds * 1_000_000_000))
                backoffSeconds = min(backoffSeconds * 2.0, 30.0)
            }
        }
    }
    // [KiwoomWebSocketClient.swift - 블럭 5/9]
    /// 단일 WebSocket 세션에서 실시간 수신 루프 및 장외·야간 반좀비 소켓 방지용 60초 프로토콜 sendPing만 병행 실행하는 메서드
    private func runReceiveAndWatchdogLoop(task: URLSessionWebSocketTask) async {
        let watchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard let self = self else { break }
                if await self.shouldSendOffHoursHealthPing() {
                    await self.performProtocolPingHealthCheck(on: task)
                }
            }
        }
        defer { watchdogTask.cancel() }
        
        while shouldMaintainConnection && isSocketOpen && !Task.isCancelled {
            do {
                let message = try await task.receive()
                self.lastMessageTimestamp = Date()
                switch message {
                case .string(let text):
                    await handleIncomingText(text, task: task)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        await handleIncomingText(text, task: task)
                    }
                @unknown default:
                    break
                }
            } catch {
                if shouldMaintainConnection {
                    emitSocketLog("⚠️ [WS 수신 중단] " + error.localizedDescription, isError: true)
                }
                break
            }
        }
    }
    
    /// 장외·야간 시간대에 60초마다 프로토콜 레벨 sendPing 헬스체크가 필요한지 판별하는 헬퍼 메서드
    private func shouldSendOffHoursHealthPing() -> Bool {
        guard isSocketOpen, !isActiveTradingWindow(at: Date()) else { return false }
        let now = Date()
        return now.timeIntervalSince(lastMessageTimestamp) >= 60.0
        && now.timeIntervalSince(lastPingSentTimestamp) >= 60.0
    }
    
    /// WebSocket 프로토콜 레벨 Ping을 전송하여 10초 내 Pong 응답이 없으면 반좀비(Half-Open) 소켓을 재연결하는 헬퍼 메서드
    private func performProtocolPingHealthCheck(on task: URLSessionWebSocketTask) async {
        self.lastPingSentTimestamp = Date()
        let pongReceived = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            let completedState = OSAllocatedUnfairLock(initialState: false)
            
            task.sendPing { error in
                let shouldResume = completedState.withLock { finished -> Bool in
                    guard !finished else { return false }
                    finished = true
                    return true
                }
                if shouldResume {
                    cont.resume(returning: error == nil)
                }
            }
            
            Task {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                let shouldResume = completedState.withLock { finished -> Bool in
                    guard !finished else { return false }
                    finished = true
                    return true
                }
                if shouldResume {
                    cont.resume(returning: false)
                }
            }
        }
        
        if pongReceived {
            self.lastMessageTimestamp = Date()
        } else if shouldMaintainConnection {
            emitSocketLog("⚠️ [WS 야간 Pong 타임아웃] 장외 소켓 무응답 감지 - 24시간 무중단 유지를 위해 재연결 실행", isError: true)
            task.cancel(with: .goingAway, reason: nil)
        }
    }
    // [KiwoomWebSocketClient.swift - 블럭 6/9]
    /// 키움 정기 접속 단절 시간(월~토 06:50~06:55 · 07:50~07:55, 일요일 05:00~05:15 KST)인 경우 남은 대기 초와 토큰 갱신 여부를 반환하는 헬퍼 메서드
    private func remainingMaintenanceWindow(at date: Date) -> (remainingSeconds: TimeInterval, label: String, shouldRefreshTokenAfterWindow: Bool)? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = seoulTimeZone
        let comps = cal.dateComponents([.weekday, .hour, .minute, .second], from: date)
        let weekday = comps.weekday ?? 2
        let hour = comps.hour ?? 0
        let minute = comps.minute ?? 0
        let second = comps.second ?? 0
        let totalSeconds = hour * 3600 + minute * 60 + second
        
        if weekday == 1 {
            let start = 5 * 3600
            let end = 5 * 3600 + 15 * 60 + 10
            if totalSeconds >= start && totalSeconds < end {
                return (TimeInterval(end - totalSeconds), "일요일 주간 시스템 점검(05:00~05:15)", false)
            }
        } else {
            let earlyStart = 6 * 3600 + 50 * 60
            let earlyEnd = 6 * 3600 + 55 * 60 + 10
            if totalSeconds >= earlyStart && totalSeconds < earlyEnd {
                return (TimeInterval(earlyEnd - totalSeconds), "월~토 1차 서버 재기동 점검(06:50~06:55)", false)
            }
            
            let preMarketStart = 7 * 3600 + 50 * 60
            let preMarketEnd = 7 * 3600 + 55 * 60 + 10
            if totalSeconds >= preMarketStart && totalSeconds < preMarketEnd {
                return (TimeInterval(preMarketEnd - totalSeconds), "월~토 프리마켓 전 서버 재기동 점검(07:50~07:55)", true)
            }
        }
        return nil
    }
    
    /// 현재 시각이 실시간 시세 패킷이 활발히 들어오는 거래 시간대(08:00~20:00 KST, 평일)인지 판별하는 헬퍼 메서드
    private func isActiveTradingWindow(at date: Date) -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = seoulTimeZone
        let comps = cal.dateComponents([.weekday, .hour, .minute], from: date)
        let weekday = comps.weekday ?? 2
        guard weekday >= 2 && weekday <= 6 else { return false }
        let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        return minutes >= (8 * 60) && minutes <= (20 * 60)
    }
    
    /// 거래소 옵션(KRX / NXT / SOR)에 맞춰 종목코드를 _NX / _AL / 원코드로 포맷팅하는 헬퍼 메서드
    private func formatSymbolsForSubscription(_ symbols: [String]) async -> [String] {
        let exchangeOption = SystemSettingsStore.current.exchangeOption
        var formattedSymbols: [String] = .init()
        
        for symbol in symbols {
            let clean = symbol
                .replacingOccurrences(of: "_NX", with: "")
                .replacingOccurrences(of: "_AL", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            
            switch exchangeOption {
            case .krx:
                formattedSymbols.append(clean)
            case .nxt:
                let nxtSupported = await LocalStockMasterDatabase.shared.isNXTEnabled(for: clean)
                formattedSymbols.append(nxtSupported ? clean + "_NX" : clean)
            case .sor:
                let nxtSupported = await LocalStockMasterDatabase.shared.isNXTEnabled(for: clean)
                formattedSymbols.append(nxtSupported ? clean + "_AL" : clean)
            }
        }
        return formattedSymbols
    }
    // [KiwoomWebSocketClient.swift - 블럭 7/9]
    /// LOGIN 승인 완료 직후 최초 1회 전체 항목(0B·0D·0g + 0J + 00·04·0s)을 grp_no:"1", refresh:"0"으로 일괄 등록하는 메서드
    private func sendInitialGroupSubscription(symbols: [String], on task: URLSessionWebSocketTask) async throws {
        let formattedSymbols = await formatSymbolsForSubscription(symbols)
        var dataList: [[String: Any]] = [
            [
                "item": ["001", "101", "201"],
                "type": ["0J"]
            ],
            [
                "item": [""],
                "type": ["00", "04", "0s"]
            ]
        ]
        if !formattedSymbols.isEmpty {
            dataList.insert([
                "item": formattedSymbols,
                "type": ["0B", "0D", "0g"]
            ], at: 0)
        }
        
        let subscribePayload: [String: Any] = [
            "trnm": "REG",
            "grp_no": "1",
            "refresh": "0",
            "data": dataList
        ]
        try await sendJSON(subscribePayload, on: task)
        self.itemToGroupNumberMap.removeAll()
        for item in formattedSymbols {
            self.itemToGroupNumberMap[item] = "1"
        }
        self.nextSubscriptionGroupNumber = 2
        
        let symbolListText = formattedSymbols.isEmpty ? "없음" : formattedSymbols.joined(separator: ", ")
        emitSocketLog("📡 [WS 초기 구독(REG grp:1, refresh:0)] 종목 " + String(formattedSymbols.count) + "개 (" + symbolListText + ") [0B·0D·0g] + 업종(0J)·체결(00/04)·장시작(0s)")
    }
    
    /// 실시간 수신 중 바스켓 변경 시 기존 grp_no:"1"을 건드리지 않고 새 그룹 번호로 추가분만 등록하고 제거분은 REMOVE 및 캐시 해제하는 메서드
    private func sendIncrementalGroupDelta(symbols: [String], on task: URLSessionWebSocketTask) async throws {
        let nextFormatted = await formatSymbolsForSubscription(symbols)
        let nextSet = Set(nextFormatted)
        let existingSet = Set(itemToGroupNumberMap.keys)
        let addedItems = nextFormatted.filter { !existingSet.contains($0) }
        let removedItems = Array(existingSet.subtracting(nextSet))
        
        if !removedItems.isEmpty {
            var itemsByGroup: [String: [String]] = .init()
            for item in removedItems {
                let grp = itemToGroupNumberMap[item] ?? "1"
                itemsByGroup[grp, default: .init()].append(item)
            }
            for (grpNo, groupItems) in itemsByGroup {
                let removePayload: [String: Any] = [
                    "trnm": "REMOVE",
                    "grp_no": grpNo,
                    "data": [
                        [
                            "item": groupItems,
                            "type": ["0B", "0D", "0g"]
                        ]
                    ]
                ]
                try? await sendJSON(removePayload, on: task)
                for item in groupItems {
                    itemToGroupNumberMap.removeValue(forKey: item)
                    purgeCachedSymbolState(for: item)
                }
                emitSocketLog("➖ [WS 증분 해지(REMOVE grp:" + grpNo + ")] " + groupItems.joined(separator: ", "))
            }
        }
        
        if !addedItems.isEmpty {
            let assignedGroupNo = String(nextSubscriptionGroupNumber)
            nextSubscriptionGroupNumber += 1
            
            let addPayload: [String: Any] = [
                "trnm": "REG",
                "grp_no": assignedGroupNo,
                "refresh": "1",
                "data": [
                    [
                        "item": addedItems,
                        "type": ["0B", "0D", "0g"]
                    ]
                ]
            ]
            try await sendJSON(addPayload, on: task)
            for item in addedItems {
                itemToGroupNumberMap[item] = assignedGroupNo
            }
            emitSocketLog("➕ [WS 격리그룹 증분 추가(REG grp:" + assignedGroupNo + ", refresh:1)] " + addedItems.joined(separator: ", "))
        }
    }
    
    /// 구독 해지된 종목의 가격·호가·시가·고가·저가 메모리 캐시를 즉시 해제하는 내부 헬퍼 메서드
    private func purgeCachedSymbolState(for formattedItem: String) {
        let cleanSymbol = formattedItem
            .replacingOccurrences(of: "_NX", with: "")
            .replacingOccurrences(of: "_AL", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSymbol.isEmpty else { return }
        lastPriceMap.removeValue(forKey: cleanSymbol)
        lastTradeBuySideMap.removeValue(forKey: cleanSymbol)
        bestAskMap.removeValue(forKey: cleanSymbol)
        bestBidMap.removeValue(forKey: cleanSymbol)
        totalAskVolMap.removeValue(forKey: cleanSymbol)
        totalBidVolMap.removeValue(forKey: cleanSymbol)
        askLevelsMap.removeValue(forKey: cleanSymbol)
        bidLevelsMap.removeValue(forKey: cleanSymbol)
        intradayOpenMap.removeValue(forKey: cleanSymbol)
        intradayHighMap.removeValue(forKey: cleanSymbol)
        intradayLowMap.removeValue(forKey: cleanSymbol)
    }
    
    /// Dictionary JSON 객체를 직렬화하여 WebSocket 문자열 프레임으로 전송하는 헬퍼 메서드
    private func sendJSON(_ object: [String: Any], on task: URLSessionWebSocketTask) async throws {
        let data = try JSONSerialization.data(withJSONObject: object)
        guard let text = String(data: data, encoding: .utf8) else { return }
        try await task.send(.string(text))
    }
    // [KiwoomWebSocketClient.swift - 블럭 8/9]
    /// 서버로부터 수신한 WebSocket 텍스트 메시지를 전문 유형(PING, LOGIN, REG, REMOVE, REAL)별로 분기 처리하는 메서드
    private func handleIncomingText(_ text: String, task: URLSessionWebSocketTask) async {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        
        let trnm = (json["trnm"] as? String) ?? ""
        if trnm == "PING" {
            try? await task.send(.string(text))
            return
        }
        
        if trnm == "LOGIN" {
            let returnCode = String(describing: json["return_code"] ?? "0")
            let returnMsg = (json["return_msg"] as? String) ?? ""
            if returnCode != "0" {
                emitSocketLog("❌ [WS LOGIN 실패] code:" + returnCode + ", msg:" + returnMsg + " -> 토큰 강제 재발급 예약", isError: true)
                shouldForceTokenRefreshOnNextConnect = true
                isSocketOpen = false
                isLoginAuthenticated = false
                task.cancel(with: .goingAway, reason: nil)
            } else {
                isLoginAuthenticated = true
                shouldForceTokenRefreshOnNextConnect = false
                emitSocketLog("✅ [WS LOGIN 성공] 서버 실시간 인증 승인 완료 -> 초기 구독(REG) 전송 시작")
                do {
                    try await sendInitialGroupSubscription(symbols: subscribedSymbols, on: task)
                } catch {
                    emitSocketLog("❌ [WS 초기 구독 전송 실패] " + error.localizedDescription, isError: true)
                }
            }
            return
        }
        
        if trnm == "REG" || trnm == "REMOVE" {
            let returnCode = String(describing: json["return_code"] ?? "0")
            let returnMsg = (json["return_msg"] as? String) ?? ""
            if returnCode != "0" {
                emitSocketLog("⚠️ [WS " + trnm + " 응답 오류] code:" + returnCode + ", msg:" + returnMsg, isError: true)
            } else {
                emitSocketLog("✔️ [WS " + trnm + " 응답 정상] " + (returnMsg.isEmpty ? "등록 반영 완료" : returnMsg))
            }
            return
        }
        
        guard trnm == "REAL" else {
            return
        }

        let realtimeResponse: WebSocketRealtimeResponse
        do {
            realtimeResponse = try WebSocketRealtimeResponse(body: text)
        } catch {
            emitSocketLog("❌ [WS REAL 응답 파싱 실패] " + error.localizedDescription, isError: true)
            return
        }

        for entry in realtimeResponse.data {
            let type = entry.type
            let rawItem = entry.item ?? ""
            let cleanSymbol = rawItem
                .replacingOccurrences(of: "_NX", with: "")
                .replacingOccurrences(of: "_AL", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let rawValues = entry.values else { continue }
            logRealtimeFIDDescriptions(apiID: type, fids: rawValues.keys)
            let values = rawValues.mapValues(\.foundationValue)
            
            if type == "0D", !cleanSymbol.isEmpty {
                if let bookTick = parseOrderBookValues(symbol: cleanSymbol, values: values) {
                    continuation?.yield(bookTick)
                }
            } else if type == "0B", !cleanSymbol.isEmpty {
                if let tick = parseTradeTickValues(symbol: cleanSymbol, values: values) {
                    continuation?.yield(tick)
                }
            } else if type == "0g", !cleanSymbol.isEmpty {
                if let refTick = parseSymbolReferenceInfo(symbol: cleanSymbol, values: values) {
                    referenceInfoContinuation?.yield(refTick)
                }
            } else if type == "0J", !cleanSymbol.isEmpty {
                if let sectorTick = parseSectorIndexTick(sectorCode: cleanSymbol, values: values) {
                    sectorContinuation?.yield(sectorTick)
                }
            } else if type == "00" || type == "04" {
                if let notice = parseExecutionOrBalanceNotice(
                    type: type,
                    itemSymbol: cleanSymbol,
                    values: values,
                    realtimeResponse: realtimeResponse
                ) {
                    noticeContinuation?.yield(notice)
                }
            } else if type == "0s" {
                if let sessionNotice = parseMarketSessionNotice(values: values) {
                    sessionNoticeContinuation?.yield(sessionNotice)
                }
            }
        }
    }

    /// 2027-01-02 19:17, Copilot: 명세 설명만 새 FID별로 로그에 표시하고 수신값은 노출하지 않습니다.
    private func logRealtimeFIDDescriptions<S: Sequence>(apiID: String, fids: S) where S.Element == String {
        let apiMetadata = KiwoomRealtimeFieldMetadataStore.shared.metadata(for: apiID)
        var newDescriptions: [String] = []
        for fid in fids.sorted() {
            let field = apiMetadata?.fields[fid]
            let fieldName = field?.koreanName.isEmpty == false ? field?.koreanName : nil
            let description = field?.description.isEmpty == false ? field?.description : nil
            var display = "FID " + fid
            if let fieldName {
                display += " " + fieldName
            }
            if let description {
                display += " — " + description
            }

            let key = apiID + "\u{0}" + fid
            guard loggedRealtimeFieldDescriptions[key] != display else { continue }
            loggedRealtimeFieldDescriptions[key] = display
            newDescriptions.append(display)
        }

        guard !newDescriptions.isEmpty else { return }
        let apiName = apiMetadata.map { "(\($0.koreanName))" } ?? ""
        for description in newDescriptions {
            emitSocketLog("📖 [WS FID 설명] " + apiID + apiName + ": " + description)
        }
    }

    /// 키움 실시간 장시작시간(0s) 패킷에서 장운영구분(215)·체결시간(20)·장시작예상잔여시간(214)을 파싱하는 메서드
    private func parseMarketSessionNotice(values: [String: Any]) -> MarketSessionNotice? {
        let opCode = (values["215"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !opCode.isEmpty else { return nil }
        let eventTime = (values["20"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let remaining = (values["214"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        
        return MarketSessionNotice(
            operationCode: opCode,
            eventTimeHHMMSS: eventTime,
            remainingTimeHHMMSS: remaining,
            timestamp: Date()
        )
    }
    // [KiwoomWebSocketClient.swift - 블럭 9/9]
    /// 키움 실시간 주식종목정보(0g) 패킷에서 기준가(307)·상한가(305)·하한가(306)·증거금율(382)·종목정보(370)를 파싱하는 메서드
    private func parseSymbolReferenceInfo(symbol: String, values: [String: Any]) -> SymbolReferenceInfoTick? {
        let basePrice = abs(parseInt(values["307"]))
        let upperPrice = abs(parseInt(values["305"]))
        let lowerPrice = abs(parseInt(values["306"]))
        let marginRate = (values["382"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let statusNote = (values["370"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        
        guard basePrice > 0 || !marginRate.isEmpty || !statusNote.isEmpty else { return nil }
        
        return SymbolReferenceInfoTick(
            symbol: symbol,
            basePrice: basePrice,
            upperLimitPrice: upperPrice,
            lowerLimitPrice: lowerPrice,
            marginRateText: marginRate,
            stockStatusNote: statusNote,
            timestamp: Date()
        )
    }
    
    /// 키움 실시간 업종지수(0J) 공식 패킷(001/101/201)에서 현재지수(10)·전일대비(11)·등락률(12)·부호(25)를 파싱하는 메서드
    private func parseSectorIndexTick(sectorCode: String, values: [String: Any]) -> SectorIndexTick? {
        let cleanCode = sectorCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanCode == "001" || cleanCode == "101" || cleanCode == "201" else { return nil }
        
        let rawPrice = parseDouble(values["10"])
        let price = abs(rawPrice)
        guard price > 0 else { return nil }
        
        var change = parseDouble(values["11"])
        var changePercent = parseDouble(values["12"])
        let signFlag = (values["25"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if signFlag == "4" || signFlag == "5" || rawPrice < 0 {
            change = -abs(change)
            changePercent = -abs(changePercent)
        } else if signFlag == "1" || signFlag == "2" {
            change = abs(change)
            changePercent = abs(changePercent)
        }
        
        return SectorIndexTick(
            sectorCode: cleanCode,
            price: price,
            change: change,
            changePercent: changePercent,
            timestamp: Date()
        )
    }
    
    /// 키움 실시간 주문체결(00) 및 잔고(04) 공식 통보 패킷을 파싱하는 메서드
    private func parseExecutionOrBalanceNotice(
        type: String,
        itemSymbol: String,
        values: [String: Any],
        realtimeResponse: WebSocketRealtimeResponse
    ) -> OrderExecutionNotice? {
        let rawCode = ((values["9001"] as? String) ?? itemSymbol)
            .replacingOccurrences(of: "_NX", with: "")
            .replacingOccurrences(of: "_AL", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawCode.isEmpty else { return nil }
        
        let stockName = (values["302"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let orderNo = (values["9203"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let sideFlag = (values["907"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let side: OrderRequest.Side? = (sideFlag == "1") ? .sell : ((sideFlag == "2") ? .buy : nil)
        
        let filledQty = abs(parseInt(values["911"]))
        let filledPrice = abs(parseInt(values["910"]))
        let holdingQty: Int? = values["930"] != nil ? abs(parseInt(values["930"])) : nil
        let avgBuyPrice: Int? = values["931"] != nil ? abs(parseInt(values["931"])) : nil
        
        return OrderExecutionNotice(
            noticeType: type,
            orderNumber: orderNo,
            symbol: rawCode,
            stockName: stockName,
            side: side,
            filledQuantity: filledQty,
            filledPrice: filledPrice,
            holdingQuantity: holdingQty,
            averageBuyPrice: avgBuyPrice,
            timestamp: Date(),
            realtimeResponse: realtimeResponse
        )
    }
    
    /// 실시간 호가잔량(0D) 공식 패킷(41~50, 51~60, 61~70, 71~80, 121, 125)을 파싱하는 메서드
    private func parseOrderBookValues(symbol: String, values: [String: Any]) -> MarketTickSnapshot? {
        var asksFrom1To10: [OrderBookLevel] = .init()
        var bidsFrom1To10: [OrderBookLevel] = .init()
        
        for idx in 0..<10 {
            let askPrice = abs(parseInt(values[String(41 + idx)]))
            let askVol = abs(parseInt(values[String(61 + idx)]))
            if askPrice > 0 { asksFrom1To10.append(OrderBookLevel(price: askPrice, volume: askVol)) }
            
            let bidPrice = abs(parseInt(values[String(51 + idx)]))
            let bidVol = abs(parseInt(values[String(71 + idx)]))
            if bidPrice > 0 { bidsFrom1To10.append(OrderBookLevel(price: bidPrice, volume: bidVol)) }
        }
        
        let bestAsk = asksFrom1To10.first?.price ?? abs(parseInt(values["41"]))
        let bestBid = bidsFrom1To10.first?.price ?? abs(parseInt(values["51"]))
        let totalAsk = abs(parseInt(values["121"]))
        let totalBid = abs(parseInt(values["125"]))
        
        if bestAsk > 0 { bestAskMap[symbol] = bestAsk }
        if bestBid > 0 { bestBidMap[symbol] = bestBid }
        if totalAsk > 0 { totalAskVolMap[symbol] = totalAsk }
        if totalBid > 0 { totalBidVolMap[symbol] = totalBid }
        if !asksFrom1To10.isEmpty { askLevelsMap[symbol] = asksFrom1To10.reversed() }
        if !bidsFrom1To10.isEmpty { bidLevelsMap[symbol] = bidsFrom1To10 }
        
        let refPrice = lastPriceMap[symbol] ?? (bestBid > 0 ? bestBid : bestAsk)
        guard refPrice > 0 else { return nil }
        let isBuySide = lastTradeBuySideMap[symbol] ?? true
        
        return MarketTickSnapshot(
            symbol: symbol,
            timestamp: Date(),
            currentPrice: refPrice,
            volume: 0,
            isBuyExecution: isBuySide,
            bestAskPrice: bestAskMap[symbol] ?? refPrice,
            bestBidPrice: bestBidMap[symbol] ?? refPrice,
            totalAskVolume: totalAskVolMap[symbol] ?? 1000,
            totalBidVolume: totalBidVolMap[symbol] ?? 1000,
            askLevels: askLevelsMap[symbol] ?? .init(),
            bidLevels: bidLevelsMap[symbol] ?? .init(),
            intradayOpenPrice: intradayOpenMap[symbol] ?? 0,
            intradayHighPrice: intradayHighMap[symbol] ?? 0,
            intradayLowPrice: intradayLowMap[symbol] ?? 0
        )
    }
    
    /// 실시간 체결(0B) 공식 패킷(10, 15, 16, 17, 18)을 파싱해 MarketTickSnapshot을 생성하는 메서드
    private func parseTradeTickValues(symbol: String, values: [String: Any]) -> MarketTickSnapshot? {
        let rawPrice = parseInt(values["10"])
        let currentPrice = abs(rawPrice)
        guard currentPrice > 0 else { return nil }
        
        let rawVol = parseInt(values["15"])
        let volume = max(1, abs(rawVol))
        let isBuyExecution: Bool = (rawVol != 0) ? (rawVol > 0) : (rawPrice > 0)
        
        let openVal = abs(parseInt(values["16"]))
        let highVal = abs(parseInt(values["17"]))
        let lowVal = abs(parseInt(values["18"]))
        if openVal > 0 { intradayOpenMap[symbol] = openVal }
        if highVal > 0 { intradayHighMap[symbol] = highVal }
        if lowVal > 0 { intradayLowMap[symbol] = lowVal }
        
        lastPriceMap[symbol] = currentPrice
        lastTradeBuySideMap[symbol] = isBuyExecution
        
        return MarketTickSnapshot(
            symbol: symbol,
            timestamp: Date(),
            currentPrice: currentPrice,
            volume: volume,
            isBuyExecution: isBuyExecution,
            bestAskPrice: bestAskMap[symbol] ?? currentPrice,
            bestBidPrice: bestBidMap[symbol] ?? currentPrice,
            totalAskVolume: totalAskVolMap[symbol] ?? 1000,
            totalBidVolume: totalBidVolMap[symbol] ?? 1000,
            askLevels: askLevelsMap[symbol] ?? .init(),
            bidLevels: bidLevelsMap[symbol] ?? .init(),
            intradayOpenPrice: intradayOpenMap[symbol] ?? openVal,
            intradayHighPrice: intradayHighMap[symbol] ?? highVal,
            intradayLowPrice: intradayLowMap[symbol] ?? lowVal
        )
    }
    
    /// 다양한 원시 타입(Int, Double, 콤마 포함 String)을 안전하게 정수로 파싱하는 헬퍼 메서드
    private func parseInt(_ raw: Any?) -> Int {
        if let intVal = raw as? Int { return intVal }
        if let doubleVal = raw as? Double { return Int(doubleVal) }
        if let strVal = raw as? String {
            let cleaned = strVal.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
            return Int(cleaned) ?? 0
        }
        return 0
    }
    
    /// 다양한 원시 타입(Double, Int, 콤마 포함 String)을 안전하게 실수로 파싱하는 헬퍼 메서드
    private func parseDouble(_ raw: Any?) -> Double {
        if let doubleVal = raw as? Double { return doubleVal }
        if let intVal = raw as? Int { return Double(intVal) }
        if let strVal = raw as? String {
            let cleaned = strVal.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
            return Double(cleaned) ?? 0.0
        }
        return 0.0
    }
}
