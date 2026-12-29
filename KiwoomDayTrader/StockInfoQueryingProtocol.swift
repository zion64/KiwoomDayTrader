// [StockInfoQueryingProtocol.swift - 블럭 1/1]
// ============================================================================
// 파일명: StockInfoQueryingProtocol.swift
// 설명: 6자리 종목코드(및 거래소 접미사 _AL/_NX)를 기반으로 공식 종목명, 일간 시고저·기준가, 10호가 잔량 및 최근 10건 체결내역(ka10001+ka10004+ka10003)을 조회하는 프로토콜 모듈
// 변경이력:
// 1. 2026-12-25 15:28, 6자리 종목코드를 기반으로 증권사 API에서 공식 종목명을 조회하는 인터페이스 프로토콜 초기 정의
// 2. 2026-12-29 21:40, 장 마감 후 1분봉 역산 오차 제거를 위해 공식 일간 시가·고가·저가·기준가(OfficialStockQuoteSnapshot) 조회 규약 추가
// 3. 2026-12-29 22:38, 장 마감 후 10호가 매도·매수 잔량(ka10004) 및 통합(SOR _AL) 기준 시세 조회 필드 추가
// 4. 2026-12-29 22:55, 장 마감 후 호가창 좌하단 최근 10건 체결내역 및 체결강도 복원을 위해 ka10003 체결정보 필드 추가
// ============================================================================

import Foundation

/// 키움 주식기본정보(ka10001)·주식호가요청(ka10004)·주식체결정보(ka10003) 공식 일간 스냅샷 모델
nonisolated struct OfficialStockQuoteSnapshot: Sendable, Equatable {
    let symbol: String
    let stockName: String
    let currentPrice: Int
    let basePrice: Int
    let openPrice: Int
    let highPrice: Int
    let lowPrice: Int
    let totalAskVolume: Int
    let totalBidVolume: Int
    let askLevels: [OrderBookLevel]
    let bidLevels: [OrderBookLevel]
    let recentTrades: [RecentTradeTickRecord]
    let buyPressure: Double
}

/// 종목코드 기반 공식 종목명 및 일간 시고저·10호가·체결정보 스냅샷 조회 추상화 프로토콜
nonisolated protocol StockInfoQueryingProtocol: Sendable {
    /// 지정된 6자리 종목코드의 한글 종목명을 비동기로 조회하여 반환하는 메서드
    func fetchStockName(symbol: String) async throws -> String
    
    /// 지정된 종목코드의 공식 일간 시고저·기준가·10호가 잔량 및 최근 체결내역 스냅샷을 조회하는 메서드
    func fetchOfficialQuoteSnapshot(symbol: String) async throws -> OfficialStockQuoteSnapshot
}

/// 시뮬레이션 등 기본 구현체 하위 호환을 위한 프로토콜 기본 확장
extension StockInfoQueryingProtocol {
    func fetchOfficialQuoteSnapshot(symbol: String) async throws -> OfficialStockQuoteSnapshot {
        let name = try await fetchStockName(symbol: symbol)
        return OfficialStockQuoteSnapshot(
            symbol: symbol,
            stockName: name,
            currentPrice: 0,
            basePrice: 0,
            openPrice: 0,
            highPrice: 0,
            lowPrice: 0,
            totalAskVolume: 0,
            totalBidVolume: 0,
            askLevels: .init(),
            bidLevels: .init(),
            recentTrades: .init(),
            buyPressure: 0.0
        )
    }
}
