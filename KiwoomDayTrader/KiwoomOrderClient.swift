// [KiwoomOrderClient.swift - 블럭 1/3]
// ============================================================================
// 파일명: KiwoomOrderClient.swift
// 설명: 키움 REST API 주식 주문(kt10000/kt10001), 정정주문(kt10002) 및 취소주문(kt10003) 실행 · 영구 감사 URL 로깅 클라이언트 액터 모듈
// 변경이력:
// 1. 2026-12-26 01:12, 키움 REST API 주문 실행, NXT 프리마켓 지정가 자동 전환 및 NXT 미지원 종목 사전 차단 가드
// 2. 2026-12-26 21:58, API 호출기록 로깅 활성 시 조립된 전체 URL(baseURL + endpoint) 및 요청·응답 시스템 로그 기록 추가
// 3. 2026-12-27 00:40, LocalStockMasterDatabase 및 SystemSettingsStore 싱글톤 직접 의존을 제거하고 상위 조율자로 이관
// 4. 2026-12-30 01:25, kt10003 취소주문 거래소(현재 거래소 옵션 반영), API 로깅 스위치 준수 및 가짜 ord_no UUID 폴백 제거
// 5. 2026-12-30 01:45, 손절 지정가 1호가 추격 정정을 위한 키움 주식 정정주문(kt10002) 구현 추가
// 6. 2026-12-30 01:51, placeOrder 응답 로깅 emitApiLogIfEnabled 호출에 isError: 인자 라벨 보완
// 7. 2026-12-31 10:30, 2계층 로깅 정책 반영 — 키움 주문요청·응답(kt10000~kt10003)은 디버깅 스위치 ON/OFF 무관하게 항상 영구 감사 로깅으로 전달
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
    
    /// 키움 주문 요청·응답 로그를 디버깅 스위치 ON/OFF와 관계없이 항상 감사 로그 콜백으로 전달하는 헬퍼 메서드
    private func emitOrderAuditLog(symbol: String, message: String, isError: Bool) {
        apiLogCallback?(symbol, message, isError)
    }
    // [KiwoomOrderClient.swift - 블럭 2/3]
    /// 매수 또는 매도 주문 요청을 키움 REST API(kt10000/kt10001)로 전송하는 메서드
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
        
        emitOrderAuditLog(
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
        let orderNo = (json["ord_no"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isSuccess = (httpResponse.statusCode == 200 && returnCode == "0")
        
        emitOrderAuditLog(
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
            orderNumber: orderNo.isEmpty ? nil : orderNo,
            symbol: request.symbol,
            side: request.side,
            executedQuantity: request.quantity,
            executedPrice: request.price,
            message: "[\(exchangeCode)\(useLimitOrder ? "·지정가" : "")] \(returnMsg)"
        )
    }
    // [KiwoomOrderClient.swift - 블럭 3/3]
    ///정정주문: 미체결 지정가 주문을 새 단가로 정정하는 메서드 (kt10002) - 성공 시 새 주문번호 반환
    func modifyOrder(orderNumber: String, symbol: String, quantity: Int, newPrice: Int) async throws -> String? {
        let token = try await authManager.getValidToken()
        let baseURL = KiwoomConfig.baseURL(isMockTrading: isMockTrading)
        guard let url = URL(string: baseURL + KiwoomConfig.orderEndpoint) else {
            throw URLError(.badURL)
        }
        
        let exchangeCode = SystemSettingsStore.current.exchangeOption.kiwoomExchangeParam
        let cleanSymbol = symbol
            .replacingOccurrences(of: "_NX", with: "")
            .replacingOccurrences(of: "_AL", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let modifyQtyString = quantity > 0 ? "\(quantity)" : "0"
        
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        urlRequest.setValue("kt10002", forHTTPHeaderField: "api-id")
        urlRequest.setValue("N", forHTTPHeaderField: "cont-yn")
        urlRequest.setValue("", forHTTPHeaderField: "next-key")
        
        let payload: [String: String] = [
            "dmst_stex_tp": exchangeCode,
            "orig_ord_no": orderNumber,
            "stk_cd": cleanSymbol,
            "mdfy_qty": modifyQtyString,
            "mdfy_uv": "\(newPrice)",
            "mdfy_cond_uv": ""
        ]
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)
        
        emitOrderAuditLog(
            symbol: cleanSymbol,
            message: "[REST 호출] POST \(url.absoluteString) | api-id:kt10002 | 거래소:\(exchangeCode), 원주문:\(orderNumber), 정정수량:\(modifyQtyString), 정정단가:\(newPrice)",
            isError: false
        )
        
        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            emitOrderAuditLog(symbol: cleanSymbol, message: "[REST 응답] \(url.absoluteString) | api-id:kt10002 정정 응답 오류", isError: true)
            return nil
        }
        
        let returnCode = "\(json["return_code"] ?? -1)"
        let returnMsg = (json["return_msg"] as? String) ?? ""
        let newOrderNo = (json["ord_no"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        emitOrderAuditLog(
            symbol: cleanSymbol,
            message: "[REST 응답] \(url.absoluteString) | HTTP:\(httpResponse.statusCode), code:\(returnCode), ord_no:\(newOrderNo.isEmpty ? orderNumber : newOrderNo), msg:\(returnMsg)",
            isError: returnCode != "0"
        )
        guard returnCode == "0" else { return nil }
        return newOrderNo.isEmpty ? orderNumber : newOrderNo
    }
    
    /// 미체결 주문을 취소하는 메서드 (kt10003) - 현재 설정된 거래소(KRX/NXT/SOR) 반영
    func cancelOrder(orderNumber: String, symbol: String, quantity: Int) async throws -> Bool {
        let token = try await authManager.getValidToken()
        let baseURL = KiwoomConfig.baseURL(isMockTrading: isMockTrading)
        guard let url = URL(string: baseURL + KiwoomConfig.orderEndpoint) else {
            throw URLError(.badURL)
        }
        
        let exchangeCode = SystemSettingsStore.current.exchangeOption.kiwoomExchangeParam
        let cleanSymbol = symbol
            .replacingOccurrences(of: "_NX", with: "")
            .replacingOccurrences(of: "_AL", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cancelQtyString = quantity > 0 ? "\(quantity)" : "0"
        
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
            "stk_cd": cleanSymbol,
            "cncl_qty": cancelQtyString
        ]
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)
        
        emitOrderAuditLog(
            symbol: cleanSymbol,
            message: "[REST 호출] POST \(url.absoluteString) | api-id:kt10003 | 거래소:\(exchangeCode), 원주문:\(orderNumber), 취소수량:\(cancelQtyString)",
            isError: false
        )
        
        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            emitOrderAuditLog(symbol: cleanSymbol, message: "[REST 응답] \(url.absoluteString) | api-id:kt10003 취소 응답 오류", isError: true)
            return false
        }
        
        let returnCode = "\(json["return_code"] ?? -1)"
        let returnMsg = (json["return_msg"] as? String) ?? ""
        emitOrderAuditLog(
            symbol: cleanSymbol,
            message: "[REST 응답] \(url.absoluteString) | HTTP:\(httpResponse.statusCode), code:\(returnCode), msg:\(returnMsg)",
            isError: returnCode != "0"
        )
        return returnCode == "0"
    }
}
