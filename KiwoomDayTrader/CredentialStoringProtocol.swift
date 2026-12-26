// ============================================================================
// 파일명: CredentialStoringProtocol.swift
// 생성일시: 2026-12-25 13:41:00
// 설명: 민감한 API 인증 정보의 암호화 저장, 조회, 삭제 기능을 추상화한 인터페이스 프로토콜 모듈
// ============================================================================

import Foundation

/// API 인증 정보 보안 저장소 추상화 프로토콜
protocol CredentialStoringProtocol: Sendable {
    /// 인증 정보를 보안 저장소에 저장 또는 갱신하는 메서드
    func saveCredentials(_ credentials: ApiCredentials) throws
    
    /// 보안 저장소에서 저장된 인증 정보를 조회하는 메서드
    func loadCredentials() throws -> ApiCredentials
    
    /// 보안 저장소에서 인증 정보를 완전히 삭제하는 메서드
    func deleteCredentials() throws
}
