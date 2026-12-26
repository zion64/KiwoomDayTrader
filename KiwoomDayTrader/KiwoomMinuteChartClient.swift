// ============================================================================
// 파일명: KiwoomMinuteChartClient.swift
// 생성일시: 2026-12-25 20:54:00
// 설명: 분봉차트(ka10080) 60개 조회 후 주식기본정보(ka10001)의 장 마감 단일가 확정 현재가(cur_prc)로 최신 봉을 보정하는 클라이언트 모듈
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
    
    /// 선택된 거래소(KRX/NXT/SOR) 기준으로 분봉차트(ka10080)를 조회하고, 주식기본정보(ka10001)의 확정 현재가로 마지막 봉을 보정하는 메서드
    func fetchRecent1MinBars(symbol: String, count: Int = 60) async throws -> [IntradayCandleBar] {
        let formattedSymbol = SystemSettingsStore.current.exchangeOption.formatChartSymbol(symbol)
        var chartBars = (try? await requestMinuteChartAPI(formattedSymbol: formattedSymbol, count: count)) ?? []
        let officialPrice = (try? await requestBasicQuotePrice(formattedSymbol: formattedSymbol)) ?? 0
        
        if !chartBars.isEmpty {
            if officialPrice > 0, let lastIdx = chartBars.indices.last {
                chartBars[lastIdx].close = officialPrice
                chartBars[lastIdx].high = max(chartBars[lastIdx].high, officialPrice)
                chartBars[lastIdx].low = min(chartBars[lastIdx].low, officialPrice)
            }
            return chartBars
        }
        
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
    
    /// 키움 주식분봉차트조회요청(ka10080) 호출 내부 메서드
    private func requestMinuteChartAPI(formattedSymbol: String, count: Int) async throws -> [IntradayCandleBar] {
        try await rateLimiter.acquireSlot()
        let token = try await authManager.getValidToken()
        let baseURL = KiwoomConfig.baseURL(isMockTrading: isMockTrading)
        guard let url = URL(string: baseURL + KiwoomConfig.chartEndpoint) else {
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
        try await rateLimiter.acquireSlot()
        let token = try await authManager.getValidToken()
        let baseURL = KiwoomConfig.baseURL(isMockTrading: isMockTrading)
        guard let url = URL(string: baseURL + KiwoomConfig.stockInfoEndpoint) else {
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
