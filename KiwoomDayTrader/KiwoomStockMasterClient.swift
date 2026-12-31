// [KiwoomStockMasterClient.swift - 블럭 1/2]
// ============================================================================
// 파일명: KiwoomStockMasterClient.swift
// 생성일시: 2026-12-25 22:57:00
// 설명: 키움 REST API 종목정보 리스트(ka10099)를 호출하여 코스피(0)·코스닥(10) 전체 상장 종목코드와 종목명을 조회하는 클라이언트 모듈
// 변경이력:
// 1. 2026-12-25 22:57, 키움 REST API 종목정보 리스트(ka10099) 기반 코스피(0)·코스닥(10) 전 종목 마스터 조회 구현
// 2. 2026-12-31 18:33, KiwoomConfig.getURL("ka10099", isMockTrading:) 단일 진입점 일원화 및 CharacterSet.whitespacesAndNewlines 명시
// ============================================================================

import Foundation

/// 키움 REST API 전 종목 마스터(ka10099) 조회 클라이언트 액터
actor KiwoomStockMasterClient {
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
    
    /// 코스피(0) 및 코스닥(10) 전체 상장 종목을 조회하여 [종목코드: 종목명] 사전으로 반환하는 메서드
    func fetchAllListedStocks() async throws -> [String: String] {
        var combined: [String: String] = .init()
        
        // 0: 코스피, 10: 코스닥
        for marketType in ["0", "10"] {
            if let marketStocks = try? await fetchMarketStocks(marketType: marketType) {
                for (code, name) in marketStocks {
                    combined[code] = name
                }
            }
        }
        return combined
    }
    // [KiwoomStockMasterClient.swift - 블럭 2/2]
    /// 특정 시장 구분(0: 코스피, 10: 코스닥)의 종목 리스트(ka10099)를 조회하는 내부 메서드
    private func fetchMarketStocks(marketType: String) async throws -> [String: String] {
        let token = try await authManager.getValidToken()
        guard let url = URL(string: KiwoomConfig.getURL("ka10099", isMockTrading: isMockTrading)) else {
            throw URLError(.badURL)
        }
        
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        urlRequest.setValue("ka10099", forHTTPHeaderField: "api-id")
        urlRequest.setValue("N", forHTTPHeaderField: "cont-yn")
        urlRequest.setValue("", forHTTPHeaderField: "next-key")
        
        let payload: [String: String] = [
            "mrkt_tp": marketType
        ]
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)
        
        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .init()
        }
        
        let rawList = (json["list"] as? [[String: Any]])
        ?? (json["stk_list"] as? [[String: Any]])
        ?? .init()
        
        var result: [String: String] = .init()
        for item in rawList {
            let rawCode = (item["code"] as? String) ?? (item["stk_cd"] as? String) ?? ""
            let cleanCode = rawCode
                .replacingOccurrences(of: "A", with: "")
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
            let rawName = (item["name"] as? String) ?? (item["stk_nm"] as? String) ?? ""
            let name = rawName.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
            
            if cleanCode.count == 6, !name.isEmpty {
                result[cleanCode] = name
            }
        }
        return result
    }
}
