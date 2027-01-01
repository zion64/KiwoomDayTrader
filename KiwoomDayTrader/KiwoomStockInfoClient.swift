// [KiwoomStockInfoClient.swift - 블럭 1/4]
// ============================================================================
// 파일명: KiwoomStockInfoClient.swift
// 설명: 거래소 설정(KRX/NXT/SOR _AL/_NX) 반영 키움 주식기본정보(ka10001) 및 장외 전용 주식호가(ka10004)·체결정보(ka10003) 조회 모듈
// 변경이력:
// 1. 2026-12-25 15:28, 키움증권 주식기본정보요청 API(ka10001, /api/dostk/stkinfo)를 호출하여 종목코드를 공식 종목명으로 변환
// 2. 2026-12-26 23:05, API 호출기록 로깅 스위치 활성 시 종목 조회 최종 URL(baseURL + endpoint) 및 응답 로그 기록 추가
// 3. 2026-12-29 21:40, ka10001 응답 JSON에서 공식 일간 시가(open_pric)·고가(high_pric)·저가(low_pric)·기준가·현재가 파싱 추가
// 4. 2026-12-29 22:38, 통합(SOR _AL)·NXT(_NX) 거래소 접미사 적용 및 주식호가요청(ka10004, /api/dostk/mrkcond) 10단계 매도·매수 호가잔량 조회 연동
// 5. 2026-12-29 22:52, ka10004 최우선 1차 호가·잔량 공식 키(sel_fpr_bid/sel_fpr_req, buy_fpr_bid/buy_fpr_req) 우선 파싱 적용으로 10단계 전체 완성
// 6. 2026-12-29 22:55, 장 마감 후 호가창 좌하단 최근 10건 체결내역 및 체결강도 복원을 위해 ka10003(/api/dostk/stkinfo) 조회 추가
// 7. 2026-12-30 07:19, 장중(평일 08:00~20:00 KST) 실시간 0B·0D 유입 구간에서는 ka10004·ka10003 워밍업을 생략해 초기 로딩 속도 2배 단축
// 8. 2026-12-31 18:25, ka10001·ka10004·ka10003 접속 URL 조립만 KiwoomConfig.getURL(_:isMockTrading:) 단일 호출로 일원화
// 9. 2026-12-31 21:37, Postman 공식 스펙 검증 결과에 따라 비공식 추측성 키(sel_1th_pre_bid, mac_pric, pred_close_pric, trde_qty 등) 전부 제거 및 공식 필드만 사용하도록 정리
// 10. 2027-01-01 18:18, REST API 응답별 부분 업데이트를 즉시 전달하고 API별 실패 시 다른 응답 처리는 계속하도록 변경
// ============================================================================

import Foundation

/// 키움 REST API 주식기본정보(ka10001)·주식호가(ka10004)·주식체결정보(ka10003) 조회 클라이언트 액터
actor KiwoomStockInfoClient: StockInfoQueryingProtocol {
    typealias ApiLogCallback = @Sendable (_ symbol: String?, _ message: String, _ isError: Bool) -> Void
    
    private let isMockTrading: Bool
    private let authManager: AuthManagingProtocol
    private let rateLimiter: RateLimitingProtocol
    private let session: URLSession
    private var apiLogCallback: ApiLogCallback?
    
    init(
        isMockTrading: Bool,
        authManager: AuthManagingProtocol,
        rateLimiter: RateLimitingProtocol,
        session: URLSession = .shared,
        apiLogCallback: ApiLogCallback? = nil
    ) {
        self.isMockTrading = isMockTrading
        self.authManager = authManager
        self.rateLimiter = rateLimiter
        self.session = session
        self.apiLogCallback = apiLogCallback
    }
    
    func setApiLogCallback(_ callback: ApiLogCallback?) {
        self.apiLogCallback = callback
    }
    
    /// 키움 주식기본정보요청(ka10001) API를 호출하여 종목명(stk_nm)을 반환하는 메서드
    func fetchStockName(symbol: String) async throws -> String {
        let snapshot = try await fetchOfficialQuoteSnapshot(symbol: symbol)
        return snapshot.stockName
    }
    // [KiwoomStockInfoClient.swift - 블럭 2/4]
    /// 거래소 설정(KRX / NXT / SOR)과 NXT 지원 여부에 맞춰 API 요청용 종목코드(예: 005930_AL)를 생성하는 헬퍼 메서드
    private func resolveExchangeQualifiedSymbol(_ rawSymbol: String) async -> (clean: String, apiSymbol: String) {
        let clean = rawSymbol
            .replacingOccurrences(of: "_NX", with: "")
            .replacingOccurrences(of: "_AL", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let exchangeOpt = SystemSettingsStore.current.exchangeOption
        switch exchangeOpt {
        case .krx:
            return (clean, clean)
        case .nxt:
            let ok = await LocalStockMasterDatabase.shared.isNXTEnabled(for: clean)
            return (clean, ok ? clean + "_NX" : clean)
        case .sor:
            let ok = await LocalStockMasterDatabase.shared.isNXTEnabled(for: clean)
            return (clean, ok ? clean + "_AL" : clean)
        }
    }
    
    /// 현재 시각이 휴장일이 아닌 평일의 실시간 WebSocket(0B·0D) 운영 시간대(08:00~20:00 KST)인지 판별하는 헬퍼 메서드
    private func isActiveRealtimeMarketWindow(at date: Date = Date()) -> Bool {
        let isHoliday = KRXMarketHolidayCalendar.holidayDescription(for: date) != nil
        return Self.isWithinRealtimeOrderBookWindow(at: date, isHoliday: isHoliday)
    }

    nonisolated static func isWithinRealtimeOrderBookWindow(at date: Date, isHoliday: Bool) -> Bool {
        guard !isHoliday else { return false }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let comps = cal.dateComponents([.weekday, .hour, .minute], from: date)
        let weekday = comps.weekday ?? 2
        guard weekday >= 2 && weekday <= 6 else { return false }
        let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        return minutes >= (8 * 60) && minutes < (20 * 60)
    }
    
    /// 휴장일이 아닌 평일 08:00~20:00에는 ka10001만 호출하고, 나머지 시간에는 ka10004·ka10003까지 조회하여 공식 스냅샷을 반환하는 메서드
    /// - Parameter symbol: 조회할 종목코드(예: "005930"). 거래소 접미사(_NX/_AL)가 있으면 제거한 뒤 현재 거래소 설정에 맞춰 API 요청 코드를 생성합니다.
    func fetchOfficialQuoteSnapshot(symbol: String) async throws -> OfficialStockQuoteSnapshot {
        try await fetchOfficialQuoteSnapshot(symbol: symbol, onUpdate: { _ in })
    }

    func fetchOfficialQuoteSnapshot(
        symbol: String,
        onUpdate: @escaping @MainActor @Sendable (OfficialStockQuoteUpdate) -> Void
    ) async throws -> OfficialStockQuoteSnapshot {
        let resolved = await resolveExchangeQualifiedSymbol(symbol)
        let cleanSymbol = resolved.clean
        let apiSymbol = resolved.apiSymbol
        
        try await rateLimiter.acquireSlot()
        let token = try await authManager.getValidToken()
        guard let url = URL(string: KiwoomConfig.getURL("ka10001", isMockTrading: isMockTrading)) else {
            throw URLError(.badURL)
        }
        
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        urlRequest.setValue("ka10001", forHTTPHeaderField: "api-id")
        urlRequest.setValue("N", forHTTPHeaderField: "cont-yn")
        urlRequest.setValue("", forHTTPHeaderField: "next-key")
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: ["stk_cd": apiSymbol])
        
        emitApiLogIfEnabled(
            symbol: cleanSymbol,
            message: "[REST 호출] POST \(url.absoluteString) | api-id:ka10001 | stk_cd:\(apiSymbol)",
            isError: false
        )
        // [KiwoomStockInfoClient.swift - 블럭 3/4]
        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            emitApiLogIfEnabled(
                symbol: cleanSymbol,
                message: "[REST 응답] \(url.absoluteString) | api-id:ka10001 서버 응답 오류",
                isError: true
            )
            throw URLError(.badServerResponse)
        }
        
        let returnCode = (json["return_code"] as? Int) ?? Int(json["return_code"] as? String ?? "-1") ?? -1
        let trimmedName = (json["stk_nm"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard returnCode == 0, !trimmedName.isEmpty else {
            emitApiLogIfEnabled(
                symbol: cleanSymbol,
                message: "[REST 응답] \(url.absoluteString) | HTTP:\(httpResponse.statusCode), code:\(returnCode), 종목정보 조회 실패",
                isError: true
            )
            throw URLError(.cannotParseResponse)
        }
        
        let signedCurrent = parsePriceInt(json["cur_prc"])
        let currentPrice = abs(signedCurrent)
        let signedDiff = parsePriceInt(json["pred_pre"])
        let parsedBase = abs(parsePriceInt(json["base_pric"]))
        let basePrice = parsedBase > 0 ? parsedBase : max(0, currentPrice - signedDiff)
        let openPrice = abs(parsePriceInt(json["open_pric"]))
        let highPrice = abs(parsePriceInt(json["high_pric"]))
        let lowPrice = abs(parsePriceInt(json["low_pric"]))

        let basicInfo = OfficialStockBasicInfoUpdate(
            symbol: cleanSymbol,
            stockName: trimmedName,
            currentPrice: currentPrice,
            basePrice: basePrice,
            openPrice: openPrice,
            highPrice: highPrice,
            lowPrice: lowPrice
        )
        let basicInfoUpdate = OfficialStockQuoteUpdate.basicInfo(basicInfo)
        var snapshot = OfficialStockQuoteSnapshot.empty(symbol: cleanSymbol).applying(basicInfoUpdate)
        await onUpdate(basicInfoUpdate)

        if isActiveRealtimeMarketWindow() {
            return snapshot
        }
        
        if let orderBook = await fetchOrderBookSnapshot(
            apiSymbol: apiSymbol,
            cleanSymbol: cleanSymbol,
            token: token
        ) {
            let orderBookUpdate = OfficialStockQuoteUpdate.orderBook(
                OfficialOrderBookUpdate(
                    symbol: cleanSymbol,
                    totalAskVolume: orderBook.totalAsk,
                    totalBidVolume: orderBook.totalBid,
                    askLevels: orderBook.asks,
                    bidLevels: orderBook.bids
                )
            )
            snapshot = snapshot.applying(orderBookUpdate)
            await onUpdate(orderBookUpdate)
        }

        if let tradeInfo = await fetchRecentTradesSnapshot(
            apiSymbol: apiSymbol,
            cleanSymbol: cleanSymbol,
            token: token
        ) {
            let recentTradesUpdate = OfficialStockQuoteUpdate.recentTrades(
                OfficialRecentTradesUpdate(
                    symbol: cleanSymbol,
                    recentTrades: tradeInfo.trades,
                    buyPressure: tradeInfo.buyPressure
                )
            )
            snapshot = snapshot.applying(recentTradesUpdate)
            await onUpdate(recentTradesUpdate)
        }
        return snapshot
    }
    // [KiwoomStockInfoClient.swift - 블럭 4/4]
    /// 키움 주식호가요청(ka10004) 공식 응답 스펙(sel_fpr_bid/buy_fpr_bid 및 2~10차 호가·잔량)을 파싱하는 내부 메서드
    private func fetchOrderBookSnapshot(
        apiSymbol: String,
        cleanSymbol: String,
        token: String
    ) async -> (asks: [OrderBookLevel], bids: [OrderBookLevel], totalAsk: Int, totalBid: Int)? {
        guard let url = URL(string: KiwoomConfig.getURL("ka10004", isMockTrading: isMockTrading)) else {
            emitApiLogIfEnabled(
                symbol: cleanSymbol,
                message: "[REST 응답] api-id:ka10004 조회 URL 오류",
                isError: true
            )
            return nil
        }
        try? await rateLimiter.acquireSlot()
        
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        req.setValue("ka10004", forHTTPHeaderField: "api-id")
        req.setValue("N", forHTTPHeaderField: "cont-yn")
        req.setValue("", forHTTPHeaderField: "next-key")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["stk_cd": apiSymbol])
        
        guard let (data, response) = try? await session.data(for: req),
              let httpResp = response as? HTTPURLResponse, httpResp.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            emitApiLogIfEnabled(
                symbol: cleanSymbol,
                message: "[REST 응답] \(url.absoluteString) | api-id:ka10004 전송 또는 응답 오류",
                isError: true
            )
            return nil
        }
        let returnCode = parsePriceInt(json["return_code"])
        guard returnCode == 0 else {
            emitApiLogIfEnabled(
                symbol: cleanSymbol,
                message: "[REST 응답] \(url.absoluteString) | api-id:ka10004 code:\(returnCode)",
                isError: true
            )
            return nil
        }
        
        let askPriceKeys = [
            "sel_fpr_bid", "sel_2th_pre_bid", "sel_3th_pre_bid", "sel_4th_pre_bid", "sel_5th_pre_bid",
            "sel_6th_pre_bid", "sel_7th_pre_bid", "sel_8th_pre_bid", "sel_9th_pre_bid", "sel_10th_pre_bid"
        ]
        let askVolKeys = [
            "sel_fpr_req", "sel_2th_pre_req", "sel_3th_pre_req", "sel_4th_pre_req", "sel_5th_pre_req",
            "sel_6th_pre_req", "sel_7th_pre_req", "sel_8th_pre_req", "sel_9th_pre_req", "sel_10th_pre_req"
        ]
        let bidPriceKeys = [
            "buy_fpr_bid", "buy_2th_pre_bid", "buy_3th_pre_bid", "buy_4th_pre_bid", "buy_5th_pre_bid",
            "buy_6th_pre_bid", "buy_7th_pre_bid", "buy_8th_pre_bid", "buy_9th_pre_bid", "buy_10th_pre_bid"
        ]
        let bidVolKeys = [
            "buy_fpr_req", "buy_2th_pre_req", "buy_3th_pre_req", "buy_4th_pre_req", "buy_5th_pre_req",
            "buy_6th_pre_req", "buy_7th_pre_req", "buy_8th_pre_req", "buy_9th_pre_req", "buy_10th_pre_req"
        ]
        
        var asksFrom1To10: [OrderBookLevel] = .init()
        var bidsFrom1To10: [OrderBookLevel] = .init()
        for idx in 0..<10 {
            let ap = abs(parsePriceInt(json[askPriceKeys[idx]]))
            let av = abs(parsePriceInt(json[askVolKeys[idx]]))
            if ap > 0 { asksFrom1To10.append(OrderBookLevel(price: ap, volume: av)) }
            let bp = abs(parsePriceInt(json[bidPriceKeys[idx]]))
            let bv = abs(parsePriceInt(json[bidVolKeys[idx]]))
            if bp > 0 { bidsFrom1To10.append(OrderBookLevel(price: bp, volume: bv)) }
        }
        
        let totalAsk = abs(parsePriceInt(json["tot_sel_req"]))
        let totalBid = abs(parsePriceInt(json["tot_buy_req"]))
        emitApiLogIfEnabled(
            symbol: cleanSymbol,
            message: "[REST 응답] \(url.absoluteString) | api-id:ka10004(\(apiSymbol)) 매도:\(asksFrom1To10.count)호가 매수:\(bidsFrom1To10.count)호가",
            isError: false
        )
        return (asksFrom1To10.reversed(), bidsFrom1To10, totalAsk, totalBid)
    }
    
    /// 키움 주식체결정보요청(ka10003) 공식 응답 스펙(cntr_infr: cur_prc, cntr_trde_qty, cntr_str)을 파싱하는 내부 메서드
    private func fetchRecentTradesSnapshot(
        apiSymbol: String,
        cleanSymbol: String,
        token: String
    ) async -> (trades: [RecentTradeTickRecord], buyPressure: Double)? {
        guard let url = URL(string: KiwoomConfig.getURL("ka10003", isMockTrading: isMockTrading)) else {
            emitApiLogIfEnabled(
                symbol: cleanSymbol,
                message: "[REST 응답] api-id:ka10003 조회 URL 오류",
                isError: true
            )
            return nil
        }
        try? await rateLimiter.acquireSlot()
        
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        req.setValue("ka10003", forHTTPHeaderField: "api-id")
        req.setValue("N", forHTTPHeaderField: "cont-yn")
        req.setValue("", forHTTPHeaderField: "next-key")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["stk_cd": apiSymbol])
        
        guard let (data, response) = try? await session.data(for: req),
              let httpResp = response as? HTTPURLResponse, httpResp.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            emitApiLogIfEnabled(
                symbol: cleanSymbol,
                message: "[REST 응답] \(url.absoluteString) | api-id:ka10003 전송 또는 응답 오류",
                isError: true
            )
            return nil
        }
        let returnCode = parsePriceInt(json["return_code"])
        guard returnCode == 0 else {
            emitApiLogIfEnabled(
                symbol: cleanSymbol,
                message: "[REST 응답] \(url.absoluteString) | api-id:ka10003 code:\(returnCode)",
                isError: true
            )
            return nil
        }
        
        let rows = (json["cntr_infr"] as? [[String: Any]]) ?? .init()
        var records: [RecentTradeTickRecord] = .init()
        var latestStrength: Double = 0.0
        
        for (idx, row) in rows.prefix(10).enumerated() {
            let rawPrice = parsePriceInt(row["cur_prc"])
            let price = abs(rawPrice)
            let rawQty = parsePriceInt(row["cntr_trde_qty"])
            let qty = max(1, abs(rawQty))
            guard price > 0 else { continue }
            
            let isBuy = rawQty != 0 ? (rawQty > 0) : (rawPrice >= 0)
            records.append(RecentTradeTickRecord(price: price, volume: qty, isBuyExecution: isBuy))
            
            if idx == 0 {
                let strRaw = (row["cntr_str"] as? String ?? "").replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
                if let strPct = Double(strRaw), strPct > 0 {
                    latestStrength = strPct / 100.0
                }
            }
        }
        
        emitApiLogIfEnabled(
            symbol: cleanSymbol,
            message: "[REST 응답] \(url.absoluteString) | api-id:ka10003(\(apiSymbol)) 최근체결:\(records.count)건 체결강도:\(String(format: "%.1f%%", latestStrength * 100))",
            isError: false
        )
        return (records, latestStrength)
    }
    
    /// 부호(+/-) 및 천 단위 콤마가 포함된 가격 문자열을 안전하게 정수로 파싱하는 헬퍼 메서드
    private func parsePriceInt(_ raw: Any?) -> Int {
        if let intVal = raw as? Int { return intVal }
        if let doubleVal = raw as? Double { return Int(doubleVal) }
        if let strVal = raw as? String {
            let cleaned = strVal.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            return Int(cleaned) ?? 0
        }
        return 0
    }
    
    private func emitApiLogIfEnabled(symbol: String, message: String, isError: Bool) {
        guard SystemSettingsStore.current.enableApiCallLogging else { return }
        apiLogCallback?(symbol, message, isError)
    }
}
