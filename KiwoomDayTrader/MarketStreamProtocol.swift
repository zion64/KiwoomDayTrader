// ============================================================================
// 파일명: MarketStreamProtocol.swift
// 생성일시: 2026-12-25 14:38:00
// 설명: 실시간 시세(체결 및 호가) 스트림 연결, 종목 구독, 비동기 데이터 스트림 제공을 추상화한 프로토콜 모듈
// ============================================================================

import Foundation

/// 실시간 시세 스트리밍 추상화 프로토콜
protocol MarketStreamProtocol: Sendable {
    /// WebSocket 서버에 연결하고 실시간 틱 데이터 비동기 스트림을 비동기로 반환하는 메서드
    func connectAndStream() async -> AsyncStream<MarketTickSnapshot>
    
    /// 실시간 시세를 수신할 관심종목 바스켓 리스트를 구독 요청하는 메서드
    func subscribe(symbols: [String]) async throws
    
    /// WebSocket 연결을 안전하게 종료하는 메서드
    func disconnect() async
}
