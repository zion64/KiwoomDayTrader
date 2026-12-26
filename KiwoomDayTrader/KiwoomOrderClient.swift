// ============================================================================
// 파일명: KiwoomOrderClient.swift
// 설명: 키움 REST API 주문 실행, NXT 프리마켓 지정가 자동 전환, nxtEnable != "Y" 사전 차단 및 API 호출 URL 로깅 모듈
// 변경이력:
// 1. 2026-12-26 01:12, 키움 REST API 주문 실행, NXT 프리마켓 지정가 자동 전환 및 nxtEnable != "Y" 미지원 종목 사전 차단 가드
// 2. 2026-12-26 21:58, API 호출기록 로깅 스위치 활성 시 조립된 전체 URL(baseURL + endpoint) 및 요청·응답 시스템 로그 기록 추가
// ============================================================================

import Foundation

/// 키움 REST API 주식 주문 실행 클라이언트 액터
actor KiwoomOrderClient: OrderExecutingProtocol {
    typealias ApiLogCallback = @Sendable (_ symbol: String, _ message: String, _ isError: Bool) -> Void
    
    private let isMockTrading: Bool
    private let authManager: AuthManagingProtocol
    private let accountNumber: String
    private let accountProductCode: String
    private let session: URLSession
    private let seoulTimeZone = TimeZone(identifier: "Asia/Seoul")!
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
    
    /// 매수 또는 매도 주문 요청을 키움 REST API로 전송하는 메서드 (NXT 미지원 종목 사전 차단, 지정가 전환 및 호출 URL 로깅 포함)
    func placeOrder(_ request: OrderRequest) async throws -> OrderResult {
        let sysSettings = SystemSettingsStore.current
        let exchangeCode = sysSettings.exchangeOption.rawValue
        let inNXTPreMarket = isCurrentlyNXTPreMarketWindow()
        
        // NXT 거래소 모드이거나 08:00~08:50 프리마켓 구간일 때 nxtEnable != "Y" 미지원 종목 매수 사전 차단
        if request.side == .buy && (sysSettings.exchangeOption == .nxt || inNXTPreMarket) {
            let nxtSupported = await LocalStockMasterDatabase.shared.isNXTEnabled(for: request.symbol)
            if !nxtSupported {
                return OrderResult(
                    isSuccess: false,
                    orderNumber: "",
                    symbol: request.symbol,
                    side: request.side,
                    executedQuantity: 0,
                    executedPrice: 0,
                    message: "[NXT 안전가드] 종목(\(request.symbol))은 넥스트레이드(NXT) 미지원 종목(nxtEnable != Y)이므로 주문이 차단되었습니다."
                )
            }
        }
        
        let token = try await authManager.getValidToken()
        let baseURL = KiwoomConfig.baseURL(isMockTrading: isMockTrading)
        guard let url = URL(string: baseURL + KiwoomConfig.orderEndpoint) else {
            throw URLError(.badURL)
        }
        
        let apiId = (request.side == .buy) ? "kt10000" : "kt10001"
        
        // 지정가 주문 요청이거나 NXT 프리마켓(08:00~08:50)에서는 지정가("0")로 전송
        let useLimitOrder = (request.orderType == .limit || inNXTPreMarket) && request.price > 0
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
        
        emitApiLogIfEnabled(
            symbol: request.symbol,
            message: "[REST 호출] POST \(url.absoluteString) | api-id:\(apiId) | 거래소:\(exchangeCode), 수량:\(request.quantity), 단가:\(orderPriceString), 구분:\(tradeType)",
            isError: false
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
        
        emitApiLogIfEnabled(
            symbol: request.symbol,
            message: "[REST 응답] \(url.absoluteString) | HTTP:\(httpResponse.statusCode), code:\(returnCode), ord_no:\(orderNo.isEmpty ? "-" : orderNo), msg:\(returnMsg)",
            isError: !isSuccess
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
        
        let exchangeCode = SystemSettingsStore.current.exchangeOption.rawValue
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
        
        emitApiLogIfEnabled(
            symbol: symbol,
            message: "[REST 호출] POST \(url.absoluteString) | api-id:kt10003 | 원주문:\(orderNumber), 취소수량:\(quantity)",
            isError: false
        )
        
        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            emitApiLogIfEnabled(
                symbol: symbol,
                message: "[REST 응답] \(url.absoluteString) | api-id:kt10003 취소 응답 오류",
                isError: true
            )
            return false
        }
        let returnCode = "\(json["return_code"] ?? -1)"
        let returnMsg = (json["return_msg"] as? String) ?? ""
        emitApiLogIfEnabled(
            symbol: symbol,
            message: "[REST 응답] \(url.absoluteString) | HTTP:\(httpResponse.statusCode), code:\(returnCode), msg:\(returnMsg)",
            isError: returnCode != "0"
        )
        return returnCode == "0"
    }
    
    /// 시스템 설정의 'API 호출기록 로깅' 스위치가 켜져 있을 때만 콜백으로 전체 URL 및 전문 요약을 전달하는 헬퍼 메서드
    private func emitApiLogIfEnabled(symbol: String, message: String, isError: Bool) {
        guard SystemSettingsStore.current.enableApiCallLogging else { return }
        apiLogCallback?(symbol, message, isError)
    }
    
    /// 현재 시각이 08:00 ~ 08:50 KST NXT 프리마켓 구간인지 판별하는 내부 헬퍼 메서드
    private func isCurrentlyNXTPreMarketWindow() -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = seoulTimeZone
        let comps = calendar.dateComponents([.hour, .minute], from: Date())
        let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        return minutes >= (8 * 60) && minutes < (8 * 60 + 50)
    }
}
