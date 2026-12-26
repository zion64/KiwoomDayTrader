// ============================================================================
// 파일명: MinuteChartQueryingProtocol.swift
// 생성일시: 2026-12-25 17:32:00
// 설명: 장 초반 및 앱 가동 직후 다중 분봉 추세 각도를 즉시 계산하기 위해 과거 1분봉 차트 데이터를 조회하는 프로토콜 모듈
// ============================================================================

import Foundation

/// 과거 분봉 차트 데이터 조회 추상화 프로토콜
nonisolated protocol MinuteChartQueryingProtocol: Sendable {
    /// 지정된 종목의 최근 1분봉 캔들 목록을 시간 오름차순(과거 -> 최신)으로 조회하는 메서드
    func fetchRecent1MinBars(symbol: String, count: Int) async throws -> [IntradayCandleBar]
}
