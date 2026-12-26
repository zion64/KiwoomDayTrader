// ============================================================================
// 파일명: KiwoomOrderClient.swift
// 설명: 키움 REST API 주문 실행(kt10000/kt10001/kt10003) 및 호출 URL 로깅 전담 클라이언트 액터 모듈
// 변경이력:
// 1. 2026-12-26 01:12, 키움 REST API 주문 실행, NXT 프리마켓 지정가 자동 전환 및 NXT 미지원 종목 사전 차단 가드
// 2. 2026-12-26 21:58, API 호출기록 로깅 활성 시 조립된 전체 URL(baseURL + endpoint) 및 요청·응답 시스템 로그 기록 추가
// 3. 2026-12-27 00:40, LocalStockMasterDatabase 및 SystemSettingsStore 싱글톤 직접 의존을 제거하고 상위 조율자로 이관
// ============================================================================

import Foundation

/// 키움 REST API 주식 주문 실행 전담 클라이언트 액터
actor KiwoomOrderClient: OrderExecutingProtocol {
    typealias ApiLogCallback = @Sendable (_ symbol: String, _ message: String, _ isError: Bool) -> Void
    
    private let isMockTrading: Bool
    private let authManager: AuthManagingProtocol
    private let accountNumber: String
    private let accountProductCode: String
    private let session: URLSession
    private var apiLogCallback: ApiLogCallback?
    
    init(
        isMockTrading: Bool,
        authManager: AuthManagingProtocol,
        accountNumber: String,
        accountProductCode: String = "01",
        session: URLSession = .shared,
        apiLogCallback: ApiLogCallback? = nil
    ) {
        self.isMockTrading = isMockTrading
        self.authManager = authManager
        self.accountNumber = accountNumber
        self.accountProductCode = accountProductCode
        self.session = session
        self.apiLogCallback = apiLogCallback
    }
    
    /// 외부 조율자(AutoTradingCoordinator)의 시스템 로그 수신 콜백을 연결하는 메서드
    func setApiLogCallback(_ callback: ApiLogCallback?) {
        self.apiLogCallback = callback
    }
    
    /// 매수 또는 매도 주문 요청을 키움 REST API로 전송하는 메서드
    func placeOrder(_ request: OrderRequest) async throws -> OrderResult {
        let token = try await authManager.getValidToken()
        let baseURL = KiwoomConfig.baseURL(isMockTrading: isMockTrading)
        guard let url = URL(string: baseURL + KiwoomConfig.orderEndpoint) else {
            throw URLError(.badURL)
        }
        
        let exchangeCode = request.exchangeOption.kiwoomExchangeParam
        let apiId = (request.side == .buy) ? "kt10000" : "kt10001"
        
        let useLimitOrder = (request.orderType == .limit || request.forceLimitOrder) && request.price > 0
        let tradeType = useLimitOrder ? "0" : "3"
        let orderPriceString = useLimitOrder ? "\(request.price)" : "0"
        
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        urlRequest.setValue(apiId, forHTTPHeaderField: "api-id")
        urlRequest.setValue("N", forHTTPHeaderField: "cont-yn")
        urlRequest.setValue("", forHTTPHeaderField: "next-key")
        
        let payload: [String: String] = [
            "dmst_stex_tp": exchangeCode,
            "stk_cd": request.symbol,
            "ord_qty": "\(request.quantity)",
            "ord_uv": orderPriceString,
            "trde_tp": tradeType,
            "cond_uv": ""
        ]
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)
        
        apiLogCallback?(
            request.symbol,
            "[REST 호출] POST \(url.absoluteString) | api-id:\(apiId) | 거래소:\(exchangeCode), 수량:\(request.quantity), 단가:\(orderPriceString), 구분:\(tradeType)",
            false
        )
        
        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let returnCode = "\(json["return_code"] ?? -1)"
        let returnMsg = (json["return_msg"] as? String) ?? "응답 메시지 없음"
        let orderNo = (json["ord_no"] as? String) ?? ""
        let isSuccess = (httpResponse.statusCode == 200 && returnCode == "0")
        
        apiLogCallback?(
            request.symbol,
            "[REST 응답] \(url.absoluteString) | HTTP:\(httpResponse.statusCode), code:\(returnCode), ord_no:\(orderNo.isEmpty ? "-" : orderNo), msg:\(returnMsg)",
            !isSuccess
        )
        
        guard isSuccess else {
            throw NSError(
                domain: "KiwoomOrderError",
                code: httpResponse.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "[\(exchangeCode)\(useLimitOrder ? "·지정가" : "")] 주문 거부 (코드:\(returnCode)): \(returnMsg)"]
            )
        }
        
        return OrderResult(
            isSuccess: true,
            orderNumber: orderNo.isEmpty ? UUID().uuidString : orderNo,
            symbol: request.symbol,
            side: request.side,
            executedQuantity: request.quantity,
            executedPrice: request.price,
            message: "[\(exchangeCode)\(useLimitOrder ? "·지정가" : "")] \(returnMsg)"
        )
    }
    
    /// 미체결 주문을 취소하는 메서드 (kt10003)
    func cancelOrder(orderNumber: String, symbol: String, quantity: Int) async throws -> Bool {
        let token = try await authManager.getValidToken()
        let baseURL = KiwoomConfig.baseURL(isMockTrading: isMockTrading)
        guard let url = URL(string: baseURL + KiwoomConfig.orderEndpoint) else {
            throw URLError(.badURL)
        }
        
        let exchangeCode = TradingExchangeOption.krx.kiwoomExchangeParam
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        urlRequest.setValue("kt10003", forHTTPHeaderField: "api-id")
        urlRequest.setValue("N", forHTTPHeaderField: "cont-yn")
        urlRequest.setValue("", forHTTPHeaderField: "next-key")
        
        let payload: [String: String] = [
            "dmst_stex_tp": exchangeCode,
            "orig_ord_no": orderNumber,
            "stk_cd": symbol,
            "cncl_qty": "\(quantity)"
        ]
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)
        
        apiLogCallback?(
            symbol,
            "[REST 호출] POST \(url.absoluteString) | api-id:kt10003 | 원주문:\(orderNumber), 취소수량:\(quantity)",
            false
        )
        
        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            apiLogCallback?(
                symbol,
                "[REST 응답] \(url.absoluteString) | api-id:kt10003 취소 응답 오류",
                true
            )
            return false
        }
        let returnCode = "\(json["return_code"] ?? -1)"
        let returnMsg = (json["return_msg"] as? String) ?? ""
        apiLogCallback?(
            symbol,
            "[REST 응답] \(url.absoluteString) | HTTP:\(httpResponse.statusCode), code:\(returnCode), msg:\(returnMsg)",
            returnCode != "0"
        )
        return returnCode == "0"
    }
}
