// ============================================================================
// 파일명: KiwoomOrderClient.swift
// 생성일시: 2026-12-26 01:12:00
// 설명: 키움 REST API 주문 실행, NXT 프리마켓 지정가 자동 전환 및 nxtEnable != "Y" 미지원 종목 사전 차단 가드 모듈
// ============================================================================

import Foundation

/// 키움 REST API 주식 주문 실행 클라이언트 액터
actor KiwoomOrderClient: OrderExecutingProtocol {
    private let isMockTrading: Bool
    private let authManager: AuthManagingProtocol
    private let accountNumber: String
    private let accountProductCode: String
    private let session: URLSession
    private let seoulTimeZone = TimeZone(identifier: "Asia/Seoul")!
    
    init(
        isMockTrading: Bool,
        authManager: AuthManagingProtocol,
        accountNumber: String,
        accountProductCode: String = "01",
        session: URLSession = .shared
    ) {
        self.isMockTrading = isMockTrading
        self.authManager = authManager
        self.accountNumber = accountNumber
        self.accountProductCode = accountProductCode
        self.session = session
    }
    
    /// 매수 또는 매도 주문 요청을 키움 REST API로 전송하는 메서드 (NXT 미지원 종목 사전 차단 및 지정가 자동 전환 포함)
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
        
        // NXT 프리마켓(08:00~08:50)에서는 시장가("3")가 불가하므로 최우선 호가 지정가("0")로 자동 전송
        let useLimitOrder = inNXTPreMarket && request.price > 0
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
        
        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let returnCode = "\(json["return_code"] ?? -1)"
        let returnMsg = (json["return_msg"] as? String) ?? "응답 메시지 없음"
        let orderNo = (json["ord_no"] as? String) ?? ""
        
        guard httpResponse.statusCode == 200, returnCode == "0" else {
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
        
        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }
        return "\(json["return_code"] ?? -1)" == "0"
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
