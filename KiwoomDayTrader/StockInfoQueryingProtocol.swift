// [StockInfoQueryingProtocol.swift - 블럭 1/1]
// ============================================================================
// 파일명: StockInfoQueryingProtocol.swift
// 설명: 6자리 종목코드(및 거래소 접미사 _AL/_NX)를 기반으로 공식 종목명, 일간 시고저·기준가, 10호가 잔량 및 최근 10건 체결내역(ka10001+ka10004+ka10003)을 조회하는 프로토콜 모듈
// 변경이력:
// 1. 2026-12-25 15:28, 6자리 종목코드를 기반으로 증권사 API에서 공식 종목명을 조회하는 인터페이스 프로토콜 초기 정의
// 2. 2026-12-29 21:40, 장 마감 후 1분봉 역산 오차 제거를 위해 공식 일간 시가·고가·저가·기준가(OfficialStockQuoteSnapshot) 조회 규약 추가
// 3. 2026-12-29 22:38, 장 마감 후 10호가 매도·매수 잔량(ka10004) 및 통합(SOR _AL) 기준 시세 조회 필드 추가
// 4. 2026-12-29 22:55, 장 마감 후 호가창 좌하단 최근 10건 체결내역 및 체결강도 복원을 위해 ka10003 체결정보 필드 추가
// 5. 2026-12-31 22:48, 구현 누락 시 0원 스냅샷을 조용히 반환하는 extension 기본 구현 제거 — 컴파일러가 정식 구현 여부를 엄격히 검증하도록 개선
// 6. 2027-01-01 18:18, API 응답별 공식 시세 부분 업데이트 모델 및 스트리밍 조회 콜백 추가
// ============================================================================

import Foundation

nonisolated struct OfficialStockBasicInfoUpdate: Sendable, Equatable {
    let symbol: String
    let stockName: String
    let currentPrice: Int
    let basePrice: Int
    let openPrice: Int
    let highPrice: Int
    let lowPrice: Int
}

nonisolated struct OfficialOrderBookUpdate: Sendable, Equatable {
    let symbol: String
    let totalAskVolume: Int
    let totalBidVolume: Int
    let askLevels: [OrderBookLevel]
    let bidLevels: [OrderBookLevel]
}

nonisolated struct OfficialRecentTradesUpdate: Sendable, Equatable {
    let symbol: String
    let recentTrades: [RecentTradeTickRecord]
    let buyPressure: Double
}

nonisolated enum OfficialStockQuoteUpdate: Sendable, Equatable {
    case basicInfo(OfficialStockBasicInfoUpdate)
    case orderBook(OfficialOrderBookUpdate)
    case recentTrades(OfficialRecentTradesUpdate)

    var symbol: String {
        switch self {
        case .basicInfo(let update):
            return update.symbol
        case .orderBook(let update):
            return update.symbol
        case .recentTrades(let update):
            return update.symbol
        }
    }
}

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

    init(
        symbol: String,
        stockName: String = "",
        currentPrice: Int = 0,
        basePrice: Int = 0,
        openPrice: Int = 0,
        highPrice: Int = 0,
        lowPrice: Int = 0,
        totalAskVolume: Int = 0,
        totalBidVolume: Int = 0,
        askLevels: [OrderBookLevel] = [],
        bidLevels: [OrderBookLevel] = [],
        recentTrades: [RecentTradeTickRecord] = [],
        buyPressure: Double = 0
    ) {
        self.symbol = symbol
        self.stockName = stockName
        self.currentPrice = currentPrice
        self.basePrice = basePrice
        self.openPrice = openPrice
        self.highPrice = highPrice
        self.lowPrice = lowPrice
        self.totalAskVolume = totalAskVolume
        self.totalBidVolume = totalBidVolume
        self.askLevels = askLevels
        self.bidLevels = bidLevels
        self.recentTrades = recentTrades
        self.buyPressure = buyPressure
    }

    static func empty(symbol: String) -> OfficialStockQuoteSnapshot {
        OfficialStockQuoteSnapshot(symbol: symbol)
    }

    func applying(_ update: OfficialStockQuoteUpdate) -> OfficialStockQuoteSnapshot {
        guard update.symbol == symbol else { return self }

        switch update {
        case .basicInfo(let basicInfo):
            return OfficialStockQuoteSnapshot(
                symbol: symbol,
                stockName: basicInfo.stockName,
                currentPrice: basicInfo.currentPrice,
                basePrice: basicInfo.basePrice,
                openPrice: basicInfo.openPrice,
                highPrice: basicInfo.highPrice,
                lowPrice: basicInfo.lowPrice,
                totalAskVolume: totalAskVolume,
                totalBidVolume: totalBidVolume,
                askLevels: askLevels,
                bidLevels: bidLevels,
                recentTrades: recentTrades,
                buyPressure: buyPressure
            )
        case .orderBook(let orderBook):
            return OfficialStockQuoteSnapshot(
                symbol: symbol,
                stockName: stockName,
                currentPrice: currentPrice,
                basePrice: basePrice,
                openPrice: openPrice,
                highPrice: highPrice,
                lowPrice: lowPrice,
                totalAskVolume: orderBook.totalAskVolume,
                totalBidVolume: orderBook.totalBidVolume,
                askLevels: orderBook.askLevels,
                bidLevels: orderBook.bidLevels,
                recentTrades: recentTrades,
                buyPressure: buyPressure
            )
        case .recentTrades(let trades):
            return OfficialStockQuoteSnapshot(
                symbol: symbol,
                stockName: stockName,
                currentPrice: currentPrice,
                basePrice: basePrice,
                openPrice: openPrice,
                highPrice: highPrice,
                lowPrice: lowPrice,
                totalAskVolume: totalAskVolume,
                totalBidVolume: totalBidVolume,
                askLevels: askLevels,
                bidLevels: bidLevels,
                recentTrades: trades.recentTrades,
                buyPressure: trades.buyPressure
            )
        }
    }
}

/// 종목코드 기반 공식 종목명 및 일간 시고저·10호가·체결정보 스냅샷 조회 추상화 프로토콜
nonisolated protocol StockInfoQueryingProtocol: Sendable {
    /// 지정된 6자리 종목코드의 한글 종목명을 비동기로 조회하여 반환하는 메서드
    func fetchStockName(symbol: String) async throws -> String
    
    /// 지정된 종목코드의 공식 일간 시고저·기준가·10호가 잔량 및 최근 체결내역 스냅샷을 조회하는 메서드
    func fetchOfficialQuoteSnapshot(symbol: String) async throws -> OfficialStockQuoteSnapshot

    /// 각 공식 API 응답을 파싱한 즉시 종목별 부분 업데이트를 전달하고 최종 스냅샷을 반환하는 메서드
    func fetchOfficialQuoteSnapshot(
        symbol: String,
        onUpdate: @escaping @MainActor @Sendable (OfficialStockQuoteUpdate) -> Void
    ) async throws -> OfficialStockQuoteSnapshot
}
