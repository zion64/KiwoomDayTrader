// ============================================================================
// 파일명: StockInfoQueryingProtocol.swift
// 생성일시: 2026-12-25 15:28:00
// 설명: 6자리 종목코드를 기반으로 증권사 API에서 공식 종목명을 조회하는 기능을 추상화한 프로토콜 모듈
// ============================================================================

import Foundation

/// 종목코드 기반 종목명 조회 추상화 프로토콜
nonisolated protocol StockInfoQueryingProtocol: Sendable {
    /// 지정된 6자리 종목코드의 한글 종목명을 비동기로 조회하여 반환하는 메서드
    func fetchStockName(symbol: String) async throws -> String
}
