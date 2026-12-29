// [AuthManagingProtocol.swift - 블럭 1/1]
// ============================================================================
// 파일명: AuthManagingProtocol.swift
// 설명: 증권사 API 접근 토큰의 발급, 유효성 관리 및 강제 재발급을 추상화한 인터페이스 프로토콜 모듈
// 변경이력:
// 1. 2026-12-25 13:19, 증권사 API 접근 토큰의 발급 및 유효성 관리를 추상화한 인터페이스 프로토콜 초기 정의
// 2. 2026-12-29 20:06, WebSocket LOGIN 만료 오류 시 캐시 토큰을 파기하고 강제 재발급하는 invalidateAndRefreshToken() 규약 추가
// ============================================================================

import Foundation

/// API 인증 토큰 관리 추상화 프로토콜
protocol AuthManagingProtocol: Sendable {
    /// 유효한 접근 토큰을 비동기로 반환하는 메서드
    func getValidToken() async throws -> String
    
    /// 캐시된 접근 토큰을 강제 파기하고 서버에서 신규 토큰을 재발급받는 메서드
    func invalidateAndRefreshToken() async throws -> String
}

/// 시뮬레이션 등 별도 토큰 갱신이 불필요한 구현체를 위한 기본 프로토콜 확장
extension AuthManagingProtocol {
    /// 기본 구현으로 getValidToken()을 위임하는 헬퍼 메서드
    func invalidateAndRefreshToken() async throws -> String {
        return try await getValidToken()
    }
}
