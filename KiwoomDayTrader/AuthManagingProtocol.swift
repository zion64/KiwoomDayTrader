// ============================================================================
// 파일명: AuthManagingProtocol.swift
// 생성일시: 2026-12-25 13:19:00
// 설명: 증권사 API 접근 토큰의 발급 및 유효성 관리를 추상화한 인터페이스 프로토콜 모듈
// ============================================================================

import Foundation

/// API 인증 토큰 관리 추상화 프로토콜
protocol AuthManagingProtocol: Sendable {
    /// 유효한 접근 토큰을 비동기로 반환하는 메서드
    func getValidToken() async throws -> String
}
