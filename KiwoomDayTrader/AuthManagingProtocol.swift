// [AuthManagingProtocol.swift - 블럭 1/1]
// ============================================================================
// 파일명: AuthManagingProtocol.swift
// 설명: 키움 REST API OAuth 인증 토큰 발급·갱신·폐기(au10001/au10002) 추상화 프로토콜 모듈
// 변경이력:
// 1. 2026-12-25 14:15, OAuth 접근 토큰 발급 및 캐시 관리 프로토콜 초기 정의
// 2. 2026-12-30 02:14, 만료/거절 시 강제 재발급 메서드(invalidateAndRefreshToken) 추가
// 3. 2026-12-31 19:45, 앱 정상 종료 시 명시적 토큰 폐기(au10002, /oauth2/revoke)를 위한 revokeCurrentToken() 추가
// ============================================================================

import Foundation

/// 키움 REST API OAuth 토큰 관리 추상화 프로토콜
protocol AuthManagingProtocol: Sendable {
    /// 유효한 접근 토큰을 반환하며 만료 임박 또는 미발급 시 신규 발급을 실행하는 메서드
    func getValidToken() async throws -> String
    
    /// 기존 캐시된 토큰을 무효화하고 새 토큰을 강제 재발급받는 메서드
    func invalidateAndRefreshToken() async throws -> String
    
    /// 현재 메모리에 보유 중인 유효 토큰을 키움 서버에 명시적으로 폐기(au10002) 요청하고 캐시를 초기화하는 메서드
    func revokeCurrentToken() async
}

extension AuthManagingProtocol {
    /// 테스트·목(Mock) 구현체 호환을 위한 기본 무동작(No-Op) 구현
    func revokeCurrentToken() async {}
}
