// ============================================================================
// 파일명: KiwoomAuthManager.swift
// 생성일시: 2026-12-25 19:40:00
// 설명: 키움 REST API OAuth 접근 토큰 발급(au10001) 응답을 파싱하고 HTML 점검/오류 응답 시 페이지 제목을 추출해 안내하는 인증 모듈
// ============================================================================

import Foundation

/// 키움 REST API OAuth 토큰 발급 및 캐시 관리 액터
actor KiwoomAuthManager: AuthManagingProtocol {
    private let isMockTrading: Bool
    private let appKey: String
    private let appSecret: String
    private let session: URLSession
    
    private var cachedToken: String?
    private var tokenExpirationDate: Date?
    
    init(
        isMockTrading: Bool,
        appKey: String,
        appSecret: String,
        session: URLSession = .shared
    ) {
        self.isMockTrading = isMockTrading
        self.appKey = appKey
        self.appSecret = appSecret
        self.session = session
    }
    
    /// 유효한 접근 토큰을 반환하며 만료 임박(5분 이내) 또는 미발급 시 즉시 재발급하는 메서드
    func getValidToken() async throws -> String {
        if let token = cachedToken,
           let expiration = tokenExpirationDate,
           Date().addingTimeInterval(300) < expiration {
            return token
        }
        return try await requestNewToken()
    }
    
    /// 강제로 토큰 캐시를 비우고 새 토큰을 재발급받는 메서드
    func invalidateAndRefreshToken() async throws -> String {
        cachedToken = nil
        tokenExpirationDate = nil
        return try await requestNewToken()
    }
    
    /// 키움 토큰발급 API(au10001, /oauth2/token)를 호출하여 접근 토큰을 발급받는 내부 메서드
    private func requestNewToken() async throws -> String {
        let baseURL = KiwoomConfig.baseURL(isMockTrading: isMockTrading)
        guard let url = URL(string: baseURL + "/oauth2/token") else {
            throw URLError(.badURL)
        }
        
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.setValue("au10001", forHTTPHeaderField: "api-id")
        
        let payload: [String: String] = [
            "grant_type": "client_credentials",
            "appkey": appKey.trimmingCharacters(in: .whitespacesAndNewlines),
            "secretkey": appSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        ]
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)
        
        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let rawText = String(data: data, encoding: .utf8) ?? "비정형 응답"
            let htmlTitle = extractHTMLTitle(from: rawText) ?? String(rawText.prefix(100))
            throw NSError(
                domain: "KiwoomAuthManager",
                code: httpResponse.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "서버 HTML 응답(\(baseURL)) - 안내 제목: [\(htmlTitle)]"]
            )
        }
        
        let returnCode = parseInt(json["return_code"])
        if returnCode != 0 {
            let returnMsg = (json["return_msg"] as? String) ?? "인증 오류 코드 \(returnCode)"
            throw NSError(
                domain: "KiwoomAuthManager",
                code: returnCode,
                userInfo: [NSLocalizedDescriptionKey: "토큰 발급 거절(\(returnCode)): \(returnMsg)"]
            )
        }
        
        guard let accessToken = json["token"] as? String, !accessToken.isEmpty else {
            let returnMsg = (json["return_msg"] as? String) ?? "응답에 token 필드가 없습니다"
            throw NSError(
                domain: "KiwoomAuthManager",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "토큰 수신 실패: \(returnMsg)"]
            )
        }
        
        self.cachedToken = accessToken
        self.tokenExpirationDate = parseExpirationDate(json["expires_dt"])
        return accessToken
    }
    
    /// HTML 응답 본문에서 <title>...</title> 텍스트를 추출하는 헬퍼 메서드
    private func extractHTMLTitle(from html: String) -> String? {
        guard let startRange = html.range(of: "<title>", options: .caseInsensitive),
              let endRange = html.range(of: "</title>", options: .caseInsensitive, range: startRange.upperBound..<html.endIndex) else {
            return nil
        }
        let title = html[startRange.upperBound..<endRange.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }
    
    /// 키움 만료일시 문자열(yyyyMMddHHmmss)을 Date로 변환하며 실패 시 기본 12시간 유효기간을 부여하는 헬퍼 메서드
    private func parseExpirationDate(_ raw: Any?) -> Date {
        if let str = raw as? String {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMddHHmmss"
            formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
            if let parsed = formatter.date(from: str) {
                return parsed
            }
        }
        return Date().addingTimeInterval(12 * 3600)
    }
    
    /// 문자열 또는 정수 JSON 필드를 안전하게 Int로 변환하는 헬퍼 메서드
    private func parseInt(_ raw: Any?) -> Int {
        if let intVal = raw as? Int { return intVal }
        if let strVal = raw as? String {
            return Int(strVal.trimmingCharacters(in: .whitespaces)) ?? -1
        }
        return 0
    }
}
