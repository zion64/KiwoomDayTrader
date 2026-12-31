// [KiwoomStockListClient.swift - 블럭 1/3]
// ============================================================================
// 파일명: KiwoomStockListClient.swift
// 설명: ka10099 전체 메타데이터 파싱, 시장별 시가총액 순위 산출 및 호출 URL 시스템 로그 기록 클라이언트 모듈
// 변경이력:
// 1. 2026-12-25 23:42, ka10099 전체 메타데이터 파싱 및 코스피·코스닥 각 시장 내 시가총액·시가총액순위를 산출
// 2. 2026-12-26 23:05, API 호출기록 로깅 스위치 활성 시 전종목 조회 최종 URL(baseURL + endpoint) 및 응답 로그 기록 추가
// 3. 2026-12-31 18:12, 전종목코드리스트요청(ka10099) 접속 URL 조립을 KiwoomConfig.getURL("ka10099", isMockTrading:) 단일 호출로 일원화
// ============================================================================

import Foundation

/// 키움 REST API 상장 종목 전체 리스트 및 메타데이터 조회 클라이언트 액터
actor KiwoomStockListClient {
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
    
    /// 코스피(0) 및 코스닥(10) 전체 상장 종목의 모든 메타데이터를 조회하고 시장별 시가총액 순위를 계산해 반환하는 메서드
    func fetchAllListedStocks() async throws -> [StockSearchItem] {
        var combinedResults: [StockSearchItem] = []
        let marketCodes = [("0", "KOSPI"), ("10", "KOSDAQ")]
        
        for (mrktTp, marketLabel) in marketCodes {
            try await rateLimiter.acquireSlot()
            let token = try await authManager.getValidToken()
            guard let url = URL(string: KiwoomConfig.getURL("ka10099", isMockTrading: isMockTrading)) else { continue }
            // [KiwoomStockListClient.swift - 블럭 2/3]
            var urlRequest = URLRequest(url: url)
            urlRequest.httpMethod = "POST"
            urlRequest.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
            urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
            urlRequest.setValue("ka10099", forHTTPHeaderField: "api-id")
            urlRequest.setValue("N", forHTTPHeaderField: "cont-yn")
            urlRequest.setValue("", forHTTPHeaderField: "next-key")
            
            let payload: [String: String] = ["mrkt_tp": mrktTp]
            urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)
            
            emitApiLogIfEnabled(
                message: "[REST 호출] POST \(url.absoluteString) | api-id:ka10099 | 시장:\(marketLabel)(mrkt_tp:\(mrktTp))",
                isError: false
            )
            
            let (data, response) = try await session.data(for: urlRequest)
            guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                emitApiLogIfEnabled(
                    message: "[REST 응답] \(url.absoluteString) | api-id:ka10099 (\(marketLabel)) HTTP 오류",
                    isError: true
                )
                continue
            }
            
            let list = (json["list"] as? [[String: Any]])
            ?? (json["stk_list"] as? [[String: Any]])
            ?? []
            
            emitApiLogIfEnabled(
                message: "[REST 응답] \(url.absoluteString) | HTTP:\(httpResponse.statusCode), 시장:\(marketLabel), 수신:\(list.count)종목",
                isError: false
            )
            var rawMarketItems: [StockSearchItem] = []
            for item in list {
                let rawCode = ((item["code"] as? String) ?? (item["stk_cd"] as? String) ?? "")
                    .replacingOccurrences(of: "A", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let name = ((item["name"] as? String) ?? (item["stk_nm"] as? String) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard rawCode.count == 6, !name.isEmpty else { continue }
                
                let lastPrice = abs(parseInt(item["lastPrice"]))
                let listCount = abs(parseInt(item["listCount"]))
                let (marketCap, _) = lastPrice.multipliedReportingOverflow(by: listCount)
                // [KiwoomStockListClient.swift - 블럭 3/3]
                let parsedItem = StockSearchItem(
                    symbol: rawCode,
                    name: name,
                    marketType: marketLabel,
                    marketCode: stringField(item["marketCode"]),
                    marketName: stringField(item["marketName"]),
                    lastPrice: lastPrice,
                    listCount: listCount,
                    marketCap: max(0, marketCap),
                    marketCapRank: 0,
                    upName: stringField(item["upName"]),
                    upSizeName: stringField(item["upSizeName"]),
                    companyClassName: stringField(item["companyClassName"]),
                    regDay: stringField(item["regDay"]),
                    state: stringField(item["state"]),
                    orderWarning: stringField(item["orderWarning"]),
                    auditInfo: stringField(item["auditInfo"]),
                    nxtEnable: stringField(item["nxtEnable"])
                )
                rawMarketItems.append(parsedItem)
            }
            
            let sortedByCap = rawMarketItems.sorted { lhs, rhs in
                if lhs.marketCap != rhs.marketCap {
                    return lhs.marketCap > rhs.marketCap
                }
                return lhs.symbol < rhs.symbol
            }
            
            for (idx, item) in sortedByCap.enumerated() {
                let rankedItem = StockSearchItem(
                    symbol: item.symbol,
                    name: item.name,
                    marketType: item.marketType,
                    marketCode: item.marketCode,
                    marketName: item.marketName,
                    lastPrice: item.lastPrice,
                    listCount: item.listCount,
                    marketCap: item.marketCap,
                    marketCapRank: item.marketCap > 0 ? (idx + 1) : 0,
                    upName: item.upName,
                    upSizeName: item.upSizeName,
                    companyClassName: item.companyClassName,
                    regDay: item.regDay,
                    state: item.state,
                    orderWarning: item.orderWarning,
                    auditInfo: item.auditInfo,
                    nxtEnable: item.nxtEnable
                )
                combinedResults.append(rankedItem)
            }
        }
        
        return combinedResults
    }
    
    private func emitApiLogIfEnabled(message: String, isError: Bool) {
        guard SystemSettingsStore.current.enableApiCallLogging else { return }
        apiLogCallback?(nil, message, isError)
    }
    
    private func stringField(_ raw: Any?) -> String {
        return (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    
    private func parseInt(_ raw: Any?) -> Int {
        if let intVal = raw as? Int { return intVal }
        if let doubleVal = raw as? Double { return Int(doubleVal) }
        if let strVal = raw as? String {
            let cleaned = strVal.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
            return Int(cleaned) ?? Int(Double(cleaned) ?? 0)
        }
        return 0
    }
}
