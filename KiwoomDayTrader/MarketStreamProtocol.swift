// ============================================================================
// 파일명: MarketStreamProtocol.swift
// 설명: 실시간 시세(체결·10호가), 주문체결·잔고 통보(00/04) 및 실시간 업종지수(0J) 비동기 스트림 프로토콜 모듈
// 변경이력:
// 1. 2026-12-25 14:38, 실시간 시세 스트리밍 추상화 프로토콜 초기 정의
// 2. 2026-12-27 09:58, 실시간 주문체결·잔고 통보 모델(OrderExecutionNotice) 및 executionNoticeStream() 규약 추가
// 3. 2026-12-27 10:52, WebSocket 실시간 업종지수 스트림 모델(SectorIndexTick) 및 sectorIndexStream() 규약 추가
// ============================================================================

import Foundation

/// WebSocket 실시간 주문체결(00) 및 잔고(04) 통보 스냅샷 모델
nonisolated struct OrderExecutionNotice: Sendable {
    let noticeType: String
    let orderNumber: String
    let symbol: String
    let stockName: String
    let side: OrderRequest.Side?
    let filledQuantity: Int
    let filledPrice: Int
    let holdingQuantity: Int?
    let averageBuyPrice: Int?
    let availableDeposit: Int?
    let timestamp: Date
}

/// WebSocket 실시간 업종지수(0J: 코스피 001 · 코스닥 101 · 코스피200 201) 스냅샷 모델
nonisolated struct SectorIndexTick: Sendable {
    let sectorCode: String
    let price: Double
    let change: Double
    let changePercent: Double
    let timestamp: Date
}

/// 실시간 시세·주문체결·업종지수 스트리밍 추상화 프로토콜
protocol MarketStreamProtocol: Sendable {
    /// WebSocket 서버에 연결하고 실시간 틱 데이터 비동기 스트림을 반환하는 메서드
    func connectAndStream() async -> AsyncStream<MarketTickSnapshot>
    
    /// 실시간 주문체결(00)·잔고(04) 통보 비동기 스트림을 반환하는 메서드
    func executionNoticeStream() async -> AsyncStream<OrderExecutionNotice>
    
    /// 실시간 업종지수(0J) 비동기 스트림을 반환하는 메서드
    func sectorIndexStream() async -> AsyncStream<SectorIndexTick>
    
    /// 실시간 시세를 수신할 관심종목 바스켓 리스트를 구독 요청하는 메서드
    func subscribe(symbols: [String]) async throws
    
    /// WebSocket 연결을 안전하게 종료하는 메서드
    func disconnect() async
}
