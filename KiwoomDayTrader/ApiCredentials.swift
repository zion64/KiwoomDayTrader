// ============================================================================
// 파일명: ApiCredentials.swift
// 생성일시: 2026-12-25 14:35:00
// 설명: 키움증권 REST API 인증에 필요한 실전/모의투자 구분, App Key, App Secret, 계좌번호 및 상품코드를 캡슐화하는 모델 모듈
// ============================================================================

import Foundation

/// 키움증권 API 인증 정보 및 투자 환경 설정 데이터 모델
nonisolated struct ApiCredentials: Codable, Sendable, Equatable {
    let isMockTrading: Bool
    let appKey: String
    let appSecret: String
    let accountNumber: String
    let accountProductCode: String
    
    var isValid: Bool {
        return !appKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
               !appSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
               !accountNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    
    static let empty = ApiCredentials(
        isMockTrading: true,
        appKey: "",
        appSecret: "",
        accountNumber: "",
        accountProductCode: "01"
    )
}
