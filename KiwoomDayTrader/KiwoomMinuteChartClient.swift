// [KiwoomMinuteChartClient.swift - 블럭 1/3]
// ============================================================================
// 파일명: KiwoomMinuteChartClient.swift
// 설명: 분봉차트(ka10080) 조회 시 거래소(KRX/NXT/SOR)별 _NX/_AL 통합 코드 조회로 NXT 프리마켓·애프터마켓 과거 분봉까지 로드하는 클라이언트 모듈
// 변경이력:
// 1. 2026-12-25 20:54, 분봉차트(ka10080) 60개 조회 후 주식기본정보(ka10001) 현재가 보정 구현
// 2. 2026-12-27 10:32, ka10080 차트 봉이 정상 수신된 경우 중복 ka10001 호출을 생략해 초기 카드 로딩 지연 50% 단축
// 3. 2026-12-28 08:34, NXT 및 SOR 모드에서 NXT 지원 종목의 경우 _NX / _AL 통합 코드로 분봉차트를 조회해 당일 프리마켓·애프터마켓 과거 분봉 누락 해결
// 4. 2026-12-31 18:12, ka10080 및 ka10001 접속 URL 조립을 KiwoomConfig.getURL(_:isMockTrading:) 단일 호출로 일원화
// ============================================================================

import Foundation

/// 키움 REST API 주식분봉차트(ka10080) 및 확정 현재가 스냅샷 조회 클라이언트 액터
actor KiwoomMinuteChartClient: MinuteChartQueryingProtocol {
    private let isMockTrading: Bool
    private let authManager: AuthManagingProtocol
    private let rateLimiter: RateLimitingProtocol
    private let session: URLSession
    
    init(
        isMockTrading: Bool,
        authManager: AuthManagingProtocol,
        rateLimiter: RateLimitingProtocol,
        session: URLSession = .shared
    ) {
        self.isMockTrading = isMockTrading
        self.authManager = authManager
        self.rateLimiter = rateLimiter
        self.session = session
    }
    
    /// 선택된 거래소(KRX/NXT/SOR) 기준으로 분봉차트(ka10080)를 조회하고, 비어 있을 경우 KRX 원코드 및 ka10001로 폴백하는 메서드
    func fetchRecent1MinBars(symbol: String, count: Int = 60) async throws -> [IntradayCandleBar] {
        let cleanSymbol = symbol
            .replacingOccurrences(of: "_NX", with: "")
            .replacingOccurrences(of: "_AL", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        let primarySymbol = await resolveChartSymbol(for: cleanSymbol)
        var chartBars = (try? await requestMinuteChartAPI(formattedSymbol: primarySymbol, count: count)) ?? []
        
        if chartBars.isEmpty && primarySymbol != cleanSymbol {
            chartBars = (try? await requestMinuteChartAPI(formattedSymbol: cleanSymbol, count: count)) ?? []
        }
        
        if !chartBars.isEmpty {
            return chartBars
        }
        
        let officialPrice = (try? await requestBasicQuotePrice(formattedSymbol: primarySymbol)) ?? 0
        if officialPrice > 0 {
            let nowEpoch = (Int(Date().timeIntervalSince1970) / 60) * 60
            return [
                IntradayCandleBar(
                    bucketStartEpoch: nowEpoch,
                    open: officialPrice,
                    high: officialPrice,
                    low: officialPrice,
                    close: officialPrice,
                    volume: 0
                )
            ]
        }
        
        return []
    }
    // [KiwoomMinuteChartClient.swift - 블럭 2/3]
    /// 거래소 옵션(KRX/NXT/SOR) 및 종목의 NXT 지원 여부에 따라 최적의 차트 조회 종목코드(_NX / _AL / 원코드)를 반환하는 헬퍼 메서드
    private func resolveChartSymbol(for cleanSymbol: String) async -> String {
        let exchangeOption = SystemSettingsStore.current.exchangeOption
        switch exchangeOption {
        case .krx:
            return cleanSymbol
        case .nxt:
            let nxtSupported = await LocalStockMasterDatabase.shared.isNXTEnabled(for: cleanSymbol)
            return nxtSupported ? "\(cleanSymbol)_NX" : cleanSymbol
        case .sor:
            let nxtSupported = await LocalStockMasterDatabase.shared.isNXTEnabled(for: cleanSymbol)
            return nxtSupported ? "\(cleanSymbol)_AL" : cleanSymbol
        }
    }
    
    /// 키움 주식분봉차트조회요청(ka10080) 호출 내부 메서드
    private func requestMinuteChartAPI(formattedSymbol: String, count: Int) async throws -> [IntradayCandleBar] {
        try await rateLimiter.acquireSlot(priority: .backgroundQuery)
        let token = try await authManager.getValidToken()
        guard let url = URL(string: KiwoomConfig.getURL("ka10080", isMockTrading: isMockTrading)) else {
            throw URLError(.badURL)
        }
        
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        urlRequest.setValue("ka10080", forHTTPHeaderField: "api-id")
        urlRequest.setValue("N", forHTTPHeaderField: "cont-yn")
        urlRequest.setValue("", forHTTPHeaderField: "next-key")
        
        let payload: [String: String] = [
            "stk_cd": formattedSymbol,
            "tic_scope": "1",
            "upd_stkpc_tp": "1"
        ]
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)
        
        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.badServerResponse)
        }
        
        let returnCode = parseIntValue(json["return_code"])
        guard returnCode == 0, let rawList = json["stk_min_pole_chart_qry"] as? [[String: Any]] else {
            return []
        }
        // [KiwoomMinuteChartClient.swift - 블럭 3/3]
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyyMMddHHmmss"
        dateFormatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        
        var parsedBars: [IntradayCandleBar] = []
        for item in rawList.prefix(count) {
            let timeStr = item["cntr_tm"] as? String ?? ""
            guard let date = dateFormatter.date(from: timeStr) else { continue }
            
            let epoch = (Int(date.timeIntervalSince1970) / 60) * 60
            let open = abs(parseIntValue(item["open_pric"]))
            let high = abs(parseIntValue(item["high_pric"]))
            let low = abs(parseIntValue(item["low_pric"]))
            let close = abs(parseIntValue(item["cur_prc"]))
            let volume = abs(parseIntValue(item["trde_qty"]))
            
            guard close > 0 else { continue }
            parsedBars.append(
                IntradayCandleBar(
                    bucketStartEpoch: epoch,
                    open: open > 0 ? open : close,
                    high: high > 0 ? high : close,
                    low: low > 0 ? low : close,
                    close: close,
                    volume: volume
                )
            )
        }
        
        return parsedBars.sorted { $0.bucketStartEpoch < $1.bucketStartEpoch }
    }
    
    /// 키움 주식기본정보요청(ka10001)을 호출해 장 마감 단일가 확정 현재가(cur_prc)를 조회하는 메서드
    private func requestBasicQuotePrice(formattedSymbol: String) async throws -> Int {
        try await rateLimiter.acquireSlot(priority: .backgroundQuery)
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
        
        let payload: [String: String] = ["stk_cd": formattedSymbol]
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)
        
        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return 0
        }
        
        return abs(parseIntValue(json["cur_prc"]))
    }
    
    private func parseIntValue(_ raw: Any?) -> Int {
        if let intVal = raw as? Int { return intVal }
        if let strVal = raw as? String {
            let cleaned = strVal.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
            return Int(cleaned) ?? Int(Double(cleaned) ?? 0)
        }
        return 0
    }
}
