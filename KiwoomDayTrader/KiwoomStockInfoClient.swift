// ============================================================================
// 파일명: KiwoomStockInfoClient.swift
// 설명: 키움증권 주식기본정보요청 API(ka10001) 호출 및 호출 URL 시스템 로그 기록 구현체 모듈
// 변경이력:
// 1. 2026-12-25 15:28, 키움증권 주식기본정보요청 API(ka10001, /api/dostk/stkinfo)를 호출하여 종목코드를 공식 종목명으로 변환
// 2. 2026-12-26 23:05, API 호출기록 로깅 스위치 활성 시 종목 조회 최종 URL(baseURL + endpoint) 및 응답 로그 기록 추가
// ============================================================================

import Foundation

/// 키움 REST API 주식기본정보(ka10001) 조회 클라이언트 액터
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
        
        let payload: [String: String] = ["stk_cd": symbol]
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)
        
        emitApiLogIfEnabled(
            symbol: symbol,
            message: "[REST 호출] POST \(url.absoluteString) | api-id:ka10001 | stk_cd:\(symbol)",
            isError: false
        )
        
        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            emitApiLogIfEnabled(
                symbol: symbol,
                message: "[REST 응답] \(url.absoluteString) | api-id:ka10001 서버 응답 오류",
                isError: true
            )
            throw URLError(.badServerResponse)
        }
        
        let returnCode = (json["return_code"] as? Int) ?? Int(json["return_code"] as? String ?? "-1") ?? -1
        let trimmedName = (json["stk_nm"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard returnCode == 0, !trimmedName.isEmpty else {
            emitApiLogIfEnabled(
                symbol: symbol,
                message: "[REST 응답] \(url.absoluteString) | HTTP:\(httpResponse.statusCode), code:\(returnCode), 종목명 조회 실패",
                isError: true
            )
            throw URLError(.cannotParseResponse)
        }
        
        emitApiLogIfEnabled(
            symbol: symbol,
            message: "[REST 응답] \(url.absoluteString) | HTTP:\(httpResponse.statusCode), code:0, 종목명:\(trimmedName)",
            isError: false
        )
        return trimmedName
    }
    
    private func emitApiLogIfEnabled(symbol: String, message: String, isError: Bool) {
        guard SystemSettingsStore.current.enableApiCallLogging else { return }
        apiLogCallback?(symbol, message, isError)
    }
}
