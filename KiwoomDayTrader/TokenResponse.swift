// ============================================================================
// 파일명: TokenResponse.swift
// 생성일시: 2026-12-25 14:01:00
// 설명: 키움증권 OAuth2 접근토큰 발급 API(au10001)의 공식 응답 JSON(token, token_type, expires_dt)을 매핑하는 DTO 모델 모듈
// ============================================================================

import Foundation

/// 키움 접근토큰 발급 응답 데이터 전송 객체(DTO)
struct TokenResponse: Codable, Sendable {
    let token: String
    let tokenType: String
    let expiresDt: String
    let returnCode: Int?
    let returnMsg: String?
    
    enum CodingKeys: String, CodingKey {
        case token = "token"
        case tokenType = "token_type"
        case expiresDt = "expires_dt"
        case returnCode = "return_code"
        case returnMsg = "return_msg"
    }
    
    /// yyyyMMddHHmmss 형식의 만료일시 문자열을 Date 객체로 변환하는 계산 프로퍼티
    var expirationDate: Date? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMddHHmmss"
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        return formatter.date(from: expiresDt)
    }
}
