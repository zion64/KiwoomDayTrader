// ============================================================================
// 파일명: AccountQueryingProtocol.swift
// 생성일시: 2026-12-25 14:24:00
// 설명: 증권사 계좌 평가현황 및 보유 잔고 목록 조회 기능을 추상화한 인터페이스 프로토콜 모듈
// ============================================================================

import Foundation

/// 계좌 잔고 및 평가현황 조회 추상화 프로토콜
protocol AccountQueryingProtocol: Sendable {
    /// 계좌 전체 평가현황과 보유 종목별 매입단가·수량·평가손익을 비동기로 조회하는 메서드
    func fetchAccountSummary() async throws -> AccountSummary
}
