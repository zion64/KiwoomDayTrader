// ============================================================================
// 파일명: OrderRequest.swift
// 설명: 키움증권 현금 주문 API(kt10000/kt10001) 규격에 맞춘 종목코드, 매매구분, 거래소, 지정가 강제 여부, 수량, 단가 도메인 모델 모듈
// 변경이력:
// 1. 2026-12-25 14:01, 키움증권 현금 주문 API 규격에 맞춘 기본 주문 요청 모델 생성
// 2. 2026-12-27 00:40, 하위 네트워크 클라이언트의 싱글톤 의존 제거를 위해 exchangeOption 및 forceLimitOrder 필드 추가
// 3. 2027-01-02, 최종 주문 수량·체결 가능 가격대·실시간 호가를 검사하는 진입 잔량 가드 추가
// ============================================================================

import Foundation

/// 주식 매매 주문 요청 도메인 모델
struct OrderRequest: Sendable {
    enum Side: String, Sendable {
        case buy = "BUY"
        case sell = "SELL"
    }
    
    enum OrderType: String, Sendable {
        case limit = "0"
        case market = "3"
    }
    
    let symbol: String
    let side: Side
    let orderType: OrderType
    let quantity: Int
    let price: Int
    let exchangeOption: TradingExchangeOption
    let forceLimitOrder: Bool
    
    init(
        symbol: String,
        side: Side,
        orderType: OrderType,
        quantity: Int,
        price: Int,
        exchangeOption: TradingExchangeOption = .krx,
        forceLimitOrder: Bool = false
    ) {
        self.symbol = symbol
        self.side = side
        self.orderType = orderType
        self.quantity = quantity
        self.price = price
        self.exchangeOption = exchangeOption
        self.forceLimitOrder = forceLimitOrder
    }
}

nonisolated enum OrderBookDepthGuardResult: Sendable, Equatable {
    case allowed
    case blocked(String)
}

nonisolated enum OrderBookDepthGuard {
    static let requiredDepthMultiplier = 2
    static let maximumQuoteAge: TimeInterval = 2
    static let expectedLevelCount = 10

    static func evaluate(
        request: OrderRequest,
        tick: MarketTickSnapshot?,
        now: Date = Date()
    ) -> OrderBookDepthGuardResult {
        guard request.quantity > 0 else {
            return .blocked("[호가잔량 2배 가드] 유효하지 않은 주문 수량입니다.")
        }
        let (requiredVolume, overflow) = request.quantity.multipliedReportingOverflow(
            by: requiredDepthMultiplier
        )
        guard !overflow else {
            return .blocked("[호가잔량 2배 가드] 필요 잔량 계산 범위를 초과했습니다.")
        }
        let isBuy = request.side == .buy
        let sideName = isBuy ? "매도호가" : "매수호가"
        guard let tick, tick.symbol == request.symbol else {
            return .blocked(
                "[호가잔량 2배 가드] 대상 실시간 \(sideName) 단계와 잔량이 없습니다 (단계별 필요 \(requiredVolume)주)."
            )
        }

        let levels = isBuy ? tick.askLevels : tick.bidLevels
        let updatedAt = isBuy ? tick.askLevelsUpdatedAt : tick.bidLevelsUpdatedAt
        guard let updatedAt else {
            return .blocked(
                "[호가잔량 2배 가드] 대상 \(sideName) 단계 갱신 시각이 없습니다 (현재 \(levels.count)단계, 단계별 필요 \(requiredVolume)주)."
            )
        }
        let quoteAge = now.timeIntervalSince(updatedAt)
        guard (0...maximumQuoteAge).contains(quoteAge) else {
            return .blocked(
                String(
                    format: "[호가잔량 2배 가드] 실시간 %@가 오래되었습니다 (%.2f초, 현재 %d단계, 단계별 필요 %d주).",
                    sideName,
                    quoteAge,
                    levels.count,
                    requiredVolume
                )
            )
        }
        guard levels.count == expectedLevelCount,
              Set(levels.map(\.price).filter { $0 > 0 }).count == expectedLevelCount,
              levels.allSatisfy({ $0.price > 0 && $0.volume >= 0 }) else {
            return .blocked(
                "[호가잔량 2배 가드] 대상 \(sideName)가 부분 수신되었습니다 (\(levels.count)/\(expectedLevelCount)단계, 단계별 필요 \(requiredVolume)주)."
            )
        }

        let isLimitOrder = (request.orderType == .limit || request.forceLimitOrder) && request.price > 0
        let executableLevels = levels.filter { level in
            guard isLimitOrder else { return true }
            return isBuy ? level.price <= request.price : level.price >= request.price
        }
        guard !executableLevels.isEmpty else {
            return .blocked(
                "[호가잔량 2배 가드] 주문 가격 범위에 대상 실시간 \(sideName)가 없습니다 (단계별 필요 \(requiredVolume)주)."
            )
        }
        for level in executableLevels where level.volume < requiredVolume {
            return .blocked(
                "[호가잔량 2배 가드] \(sideName) \(level.price)원 잔량 \(level.volume)주 < 필요 \(requiredVolume)주 (최종 주문 \(request.quantity)주)"
            )
        }
        return .allowed
    }
}
