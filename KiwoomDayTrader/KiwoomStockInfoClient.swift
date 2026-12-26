// ============================================================================
// 파일명: KiwoomStockInfoClient.swift
// 생성일시: 2026-12-25 15:28:00
// 설명: 키움증권 주식기본정보요청 API(ka10001, /api/dostk/stkinfo)를 호출하여 종목코드를 공식 종목명으로 변환하는 구현체 모듈
// ============================================================================

import Foundation

/// 키움 REST API 주식기본정보(ka10001) 조회 클라이언트 액터
actor KiwoomStockInfoClient: StockInfoQueryingProtocol {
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
    
    /// 키움 주식기본정보요청(ka10001) API를 호출하여 종목명(stk_nm)을 반환하는 메서드
    func fetchStockName(symbol: String) async throws -> String {
        try await rateLimiter.acquireSlot()
        let token = try await authManager.getValidToken()
        let baseURL = KiwoomConfig.baseURL(isMockTrading: isMockTrading)
        guard let url = URL(string: baseURL + "/api/dostk/stkinfo") else {
            throw URLError(.badURL)
        }
        
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        urlRequest.setValue("ka10001", forHTTPHeaderField: "api-id")
        urlRequest.setValue("N", forHTTPHeaderField: "cont-yn")
        urlRequest.setValue("", forHTTPHeaderField: "next-key")
        
        let payload: [String: String] = ["stk_cd": symbol]
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)
        
        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.badServerResponse)
        }
        
        let returnCode = (json["return_code"] as? Int) ?? Int(json["return_code"] as? String ?? "-1") ?? -1
        guard returnCode == 0,
              let stockName = json["stk_nm"] as? String,
              !stockName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw URLError(.cannotParseResponse)
        }
        
        return stockName.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
