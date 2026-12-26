// ============================================================================
// 파일명: KiwoomAccountClient.swift
// 생성일시: 2026-12-25 21:00:00
// 설명: 계좌평가현황요청(kt00004) 허용 거래소 구분(KRX/NXT)을 반영하여 예수금 및 보유 종목을 조회·파싱하는 구현체 모듈
// ============================================================================

import Foundation

/// 키움 REST API 계좌평가현황(kt00004) 조회 클라이언트 액터
actor KiwoomAccountClient: AccountQueryingProtocol {
    private let isMockTrading: Bool
    private let authManager: AuthManagingProtocol
    private let session: URLSession
    
    init(
        isMockTrading: Bool,
        authManager: AuthManagingProtocol,
        session: URLSession = .shared
    ) {
        self.isMockTrading = isMockTrading
        self.authManager = authManager
        self.session = session
    }
    
    /// 키움 계좌평가현황요청(kt00004) API를 호출하여 예수금 및 보유 종목 리스트를 반환하는 메서드
    func fetchAccountSummary() async throws -> AccountSummary {
        let token = try await authManager.getValidToken()
        let baseURL = KiwoomConfig.baseURL(isMockTrading: isMockTrading)
        guard let url = URL(string: baseURL + KiwoomConfig.accountEndpoint) else {
            throw URLError(.badURL)
        }
        
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        urlRequest.setValue("kt00004", forHTTPHeaderField: "api-id")
        urlRequest.setValue("N", forHTTPHeaderField: "cont-yn")
        urlRequest.setValue("", forHTTPHeaderField: "next-key")
        
        let exchangeParam = SystemSettingsStore.current.exchangeOption.kiwoomAccountExchangeParam
        let payload: [String: String] = [
            "qry_tp": "0",
            "dmst_stex_tp": exchangeParam
        ]
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)
        
        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let rawText = String(data: data, encoding: .utf8) ?? "알 수 없는 응답"
            throw NSError(
                domain: "KiwoomAccountClient",
                code: httpResponse.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "HTTP \(httpResponse.statusCode) 비정형 응답: \(rawText.prefix(120))"]
            )
        }
        
        let returnCode = parseInt(json["return_code"])
        if returnCode != 0 {
            let returnMsg = (json["return_msg"] as? String) ?? "서버 오류 코드 \(returnCode)"
            throw NSError(
                domain: "KiwoomAccountClient",
                code: returnCode,
                userInfo: [NSLocalizedDescriptionKey: "키움 API 거절(\(returnCode)): \(returnMsg)"]
            )
        }
        
        let ordAbleAmt = parseInt(json["ord_alow_amt"])
        let entrAmt = parseInt(json["entr"])
        let deposit = ordAbleAmt > 0 ? ordAbleAmt : entrAmt
        
        let totalPurchase = parseInt(json["tot_pur_amt"])
        let totalEval = parseInt(json["tot_evlt_amt"])
        let totalPnl = parseInt(json["tot_evlt_pl"])
        let totalRate = parseDouble(json["tot_prft_rt"])
        
        var parsedHoldings: [HoldingPosition] = []
        if let rawList = json["stk_acnt_evlt_prst"] as? [[String: Any]] {
            for item in rawList {
                let rawSymbol = (item["stk_cd"] as? String) ?? ""
                let cleanSymbol = rawSymbol
                    .replacingOccurrences(of: "A", with: "")
                    .replacingOccurrences(of: "_NX", with: "")
                    .replacingOccurrences(of: "_AL", with: "")
                    .trimmingCharacters(in: .whitespaces)
                let symbolName = (item["stk_nm"] as? String)?.trimmingCharacters(in: .whitespaces) ?? cleanSymbol
                let qty = abs(parseInt(item["rmnd_qty"]))
                let avgPrice = abs(parseInt(item["avg_prc"]))
                let curPrice = abs(parseInt(item["cur_prc"]))
                
                guard !cleanSymbol.isEmpty, qty > 0 else { continue }
                parsedHoldings.append(
                    HoldingPosition(
                        symbol: cleanSymbol,
                        symbolName: symbolName.isEmpty ? cleanSymbol : symbolName,
                        quantity: qty,
                        averageBuyPrice: avgPrice,
                        currentPrice: curPrice > 0 ? curPrice : avgPrice
                    )
                )
            }
        }
        
        return AccountSummary(
            depositAmount: deposit,
            totalPurchaseAmount: totalPurchase,
            totalEvaluationAmount: totalEval,
            totalProfitLossAmount: totalPnl,
            totalProfitLossRate: totalRate,
            holdings: parsedHoldings
        )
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
    
    private func parseDouble(_ raw: Any?) -> Double {
        if let doubleVal = raw as? Double { return doubleVal }
        if let intVal = raw as? Int { return Double(intVal) }
        if let strVal = raw as? String {
            let cleaned = strVal.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
            return Double(cleaned) ?? 0.0
        }
        return 0.0
    }
}
