// [KiwoomAuthManager.swift - 블럭 1/5]
// ============================================================================
// 파일명: KiwoomAuthManager.swift
// 설명: 키움 REST API OAuth 접근 토큰 발급(au10001)·명시적 폐기(au10002) 및 동시 요청 합류(In-Flight Coalescing) 모듈
// 변경이력:
// 1. 2026-12-25 19:40, 키움 REST API OAuth 접근 토큰 발급(au10001) 응답 파싱 및 HTML 점검 응답 안내
// 2. 2026-12-26 23:05, API 호출기록 로깅 스위치 활성 시 토큰 발급 최종 URL(baseURL + endpoint) 및 응답 로그 기록 추가
// 3. 2026-12-30 02:14, actor 재진입으로 인한 동시 au10001 중복 호출(HTTP 429) 원천 차단을 위해 inFlightRefreshTask 합류 및 1.2초 최소 호출 간격 가드 추가
// 4. 2026-12-31 10:45, 디버깅 스위치 ON/OFF 무관하게 au10001 토큰 발급 호출·응답을 기본 로깅 대상으로 항상 전달하도록 개선
// 5. 2026-12-31 18:25, KiwoomConfig 캡슐화에 맞춰 KiwoomConfig.getURL("au10001", isMockTrading:) 단일 호출만 사용하도록 정리
// 6. 2026-12-31 19:45, 앱 정상 종료 시 보유 중인 토큰을 키움 서버에 명시적으로 폐기(au10002, /oauth2/revoke)하는 revokeCurrentToken() 구현
// ============================================================================

import Foundation

/// 키움 REST API OAuth 토큰 발급 및 캐시 관리 액터
actor KiwoomAuthManager: AuthManagingProtocol {
    typealias ApiLogCallback = @Sendable (_ symbol: String?, _ message: String, _ isError: Bool) -> Void
    
    private let isMockTrading: Bool
    private let appKey: String
    private let appSecret: String
    private let session: URLSession
    private var apiLogCallback: ApiLogCallback?
    
    private var cachedToken: String?
    private var tokenExpirationDate: Date?
    private var inFlightRefreshTask: Task<String, Error>?
    private var lastTokenRequestTimestamp: Date = .distantPast
    
    init(
        isMockTrading: Bool,
        appKey: String,
        appSecret: String,
        session: URLSession = .shared,
        apiLogCallback: ApiLogCallback? = nil
    ) {
        self.isMockTrading = isMockTrading
        self.appKey = appKey
        self.appSecret = appSecret
        self.session = session
        self.apiLogCallback = apiLogCallback
    }
    
    func setApiLogCallback(_ callback: ApiLogCallback?) {
        self.apiLogCallback = callback
    }
    // [KiwoomAuthManager.swift - 블럭 2/5]
    /// 유효한 접근 토큰을 반환하며 만료 임박(5분 이내) 또는 미발급 시 진행 중인 발급 Task에 합류하거나 단일 발급을 실행하는 메서드
    func getValidToken() async throws -> String {
        if let token = cachedToken,
           let expiration = tokenExpirationDate,
           Date().addingTimeInterval(300) < expiration {
            return token
        }
        return try await coalesceTokenRequest()
    }
    
    /// 강제로 토큰 캐시를 비우고 새 토큰을 재발급받는 메서드 (이미 진행 중인 발급이 있으면 합류)
    func invalidateAndRefreshToken() async throws -> String {
        if let existingTask = inFlightRefreshTask {
            return try await existingTask.value
        }
        cachedToken = nil
        tokenExpirationDate = nil
        return try await coalesceTokenRequest()
    }
    
    /// 앱 정상 종료 시 메모리에 보관 중인 유효 토큰을 키움 서버에 명시적으로 폐기(au10002, /oauth2/revoke) 요청하는 메서드
    func revokeCurrentToken() async {
        inFlightRefreshTask?.cancel()
        inFlightRefreshTask = nil
        
        guard let tokenToRevoke = cachedToken, !tokenToRevoke.isEmpty else {
            return
        }
        cachedToken = nil
        tokenExpirationDate = nil
        
        guard let url = URL(string: KiwoomConfig.getURL("au10002", isMockTrading: isMockTrading)) else {
            return
        }
        
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 2.0
        urlRequest.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.setValue("au10002", forHTTPHeaderField: "api-id")
        
        let payload: [String: String] = [
            "appkey": appKey.trimmingCharacters(in: .whitespacesAndNewlines),
            "secretkey": appSecret.trimmingCharacters(in: .whitespacesAndNewlines),
            "token": tokenToRevoke
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: payload) else {
            return
        }
        urlRequest.httpBody = bodyData
        // [KiwoomAuthManager.swift - 블럭 3/5]
        emitTokenCallLog(
            message: "[REST 호출] POST \(url.absoluteString) | api-id:au10002 | 앱 종료 토큰 폐기 요청",
            isError: false
        )
        
        do {
            let (data, response) = try await session.data(for: urlRequest)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            let returnCode = parseInt(json["return_code"])
            let returnMsg = (json["return_msg"] as? String) ?? ""
            emitTokenCallLog(
                message: "[REST 응답] \(url.absoluteString) | HTTP:\(statusCode), code:\(returnCode), msg:\(returnMsg.isEmpty ? "토큰 폐기 완료" : returnMsg)",
                isError: !(statusCode == 200 && returnCode == 0)
            )
        } catch {
            emitTokenCallLog(
                message: "[REST 응답] \(url.absoluteString) | api-id:au10002 폐기 요청 예외: \(error.localizedDescription)",
                isError: true
            )
        }
    }
    
    /// 동시에 여러 곳에서 토큰 발급을 요청할 때 단 1회만 au10001을 호출하고 나머지는 결과를 공유하도록 합류시키는 헬퍼 메서드
    private func coalesceTokenRequest() async throws -> String {
        if let existingTask = inFlightRefreshTask {
            return try await existingTask.value
        }
        
        let task = Task<String, Error> {
            return try await self.performSingleTokenNetworkCall()
        }
        inFlightRefreshTask = task
        
        do {
            let token = try await task.value
            inFlightRefreshTask = nil
            return token
        } catch {
            inFlightRefreshTask = nil
            throw error
        }
    }
    // [KiwoomAuthManager.swift - 블럭 4/5]
    /// 키움 토큰발급 API(au10001)를 최소 1.2초 간격 가드 하에 단일 호출하여 접근 토큰을 발급받는 내부 메서드
    private func performSingleTokenNetworkCall() async throws -> String {
        let elapsed = Date().timeIntervalSince(lastTokenRequestTimestamp)
        if elapsed < 1.2 {
            let waitNanos = UInt64((1.2 - elapsed) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: waitNanos)
        }
        lastTokenRequestTimestamp = Date()
        
        guard let url = URL(string: KiwoomConfig.getURL("au10001", isMockTrading: isMockTrading)) else {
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
        
        emitTokenCallLog(
            message: "[REST 호출] POST \(url.absoluteString) | api-id:au10001 | grant_type:client_credentials",
            isError: false
        )
        
        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let rawText = String(data: data, encoding: .utf8) ?? "비정형 응답"
            let htmlTitle = extractHTMLTitle(from: rawText) ?? String(rawText.prefix(100))
            let hostLabel = url.host ?? "kiwoom.com"
            emitTokenCallLog(
                message: "[REST 응답] \(url.absoluteString) | HTTP:\(httpResponse.statusCode) 비정형/HTML 응답 [\(htmlTitle)]",
                isError: true
            )
            throw NSError(
                domain: "KiwoomAuthManager",
                code: httpResponse.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "서버 HTML 응답(\(hostLabel)) - 안내 제목: [\(htmlTitle)]"]
            )
        }
        // [KiwoomAuthManager.swift - 블럭 5/5]
        let returnCode = parseInt(json["return_code"])
        let returnMsg = (json["return_msg"] as? String) ?? ""
        if returnCode != 0 {
            let errMsg = returnMsg.isEmpty ? "인증 오류 코드 \(returnCode)" : returnMsg
            emitTokenCallLog(
                message: "[REST 응답] \(url.absoluteString) | HTTP:\(httpResponse.statusCode), code:\(returnCode), msg:\(errMsg)",
                isError: true
            )
            throw NSError(
                domain: "KiwoomAuthManager",
                code: returnCode,
                userInfo: [NSLocalizedDescriptionKey: "토큰 발급 거절(\(returnCode)): \(errMsg)"]
            )
        }
        
        guard let accessToken = json["token"] as? String, !accessToken.isEmpty else {
            let errMsg = returnMsg.isEmpty ? "응답에 token 필드가 없습니다" : returnMsg
            emitTokenCallLog(
                message: "[REST 응답] \(url.absoluteString) | HTTP:\(httpResponse.statusCode), token 누락: \(errMsg)",
                isError: true
            )
            throw NSError(
                domain: "KiwoomAuthManager",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "토큰 수신 실패: \(errMsg)"]
            )
        }
        
        let expiresDt = (json["expires_dt"] as? String) ?? "-"
        emitTokenCallLog(
            message: "[REST 응답] \(url.absoluteString) | HTTP:\(httpResponse.statusCode), code:0, 만료:\(expiresDt)",
            isError: false
        )
        
        self.cachedToken = accessToken
        self.tokenExpirationDate = parseExpirationDate(json["expires_dt"])
        return accessToken
    }
    
    /// 디버깅 스위치 ON/OFF 무관하게 au10001/au10002 토큰 로그를 기본 로깅 대상으로 항상 전달하는 헬퍼 메서드
    private func emitTokenCallLog(message: String, isError: Bool) {
        apiLogCallback?(nil, message, isError)
    }
    
    private func extractHTMLTitle(from html: String) -> String? {
        let openTag = "<" + "title>"
        let closeTag = "</" + "title>"
        guard let startRange = html.range(of: openTag, options: .caseInsensitive),
              let endRange = html.range(of: closeTag, options: .caseInsensitive, range: startRange.upperBound..<html.endIndex) else {
            return nil
        }
        let title = html[startRange.upperBound..<endRange.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }
    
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
    
    private func parseInt(_ raw: Any?) -> Int {
        if let intVal = raw as? Int { return intVal }
        if let strVal = raw as? String {
            return Int(strVal.trimmingCharacters(in: .whitespaces)) ?? -1
        }
        return 0
    }
}
