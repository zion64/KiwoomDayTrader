// [TradeRiskGuardEvaluator.swift - 블럭 1/1]
// ============================================================================
// 파일명: TradeRiskGuardEvaluator.swift
// 설명: 신규 매수·수동 주문 진입 전 다중 리스크 가드(뮤트·위험종목·0g 종목조치·0s 사이드카·시장급락·미수차단·NXT) 순수 검증 서비스
// 변경이력:
// 1. 2026-12-29 19:40, AutoTradingCoordinator에서 리스크 가드 판별 로직을 분리하고 실시간 0g 종목조치·증거금100% 가드 통합
// ============================================================================

import Foundation

/// 매수 진입 가드 검증 결과 열거형
nonisolated enum BuyEntryGuardVerdict: Sendable, Equatable {
    case allowed(safeQuantity: Int)
    case blocked(reason: String, shouldLogThrottled: Bool)
}

/// 신규 매수 및 주문 실행 전 모든 시장·종목·증거금·계좌 리스크 규칙을 순수 평가하는 도메인 서비스 구조체
struct TradeRiskGuardEvaluator {
    
    /// 자동매매 신규 매수 시그널 실행 전 모든 다중 리스크 가드를 순차 검증하는 메서드
    @MainActor
    static func evaluateAutoBuyEntry(
        symbol: String,
        orderPrice: Int,
        mutedSymbols: Set<String>,
        nameResolver: StockNameResolver,
        referenceInfo: SymbolReferenceInfoTick?,
        scheduler: MarketScheduler,
        indexService: MarketOverviewIndexService?,
        averageBasketSentiment: Int?,
        cashOrderGuard: CashOrderGuard,
        maxBudgetPerSymbol: Int,
        availableDeposit: Int
    ) -> BuyEntryGuardVerdict {
        guard orderPrice > 0 else {
            return .blocked(reason: "유효하지 않은 주문 단가(0원)", shouldLogThrottled: false)
        }
        
        if mutedSymbols.contains(symbol) {
            return .blocked(reason: "개별 종목 매수 일시 중지(뮤트) 상태", shouldLogThrottled: false)
        }
        
        if let blockReason = nameResolver.autoTradeBlockReason(for: symbol) {
            return .blocked(reason: "🛡️ 매수 시그널 자동 차단 (" + blockReason + ")", shouldLogThrottled: true)
        }
        
        if let ref = referenceInfo {
            if let realtimeReason = ref.realtimeRestrictionReason {
                return .blocked(reason: "🛡️ 실시간 종목정보(0g) 차단 (" + realtimeReason + ")", shouldLogThrottled: true)
            }
            if cashOrderGuard.preventMarginTrading && ref.isMargin100Percent {
                let effectiveBudget = min(maxBudgetPerSymbol, availableDeposit)
                if effectiveBudget < orderPrice {
                    return .blocked(reason: "🛡️ 증거금 100%(증100) 종목 현금 부족 차단", shouldLogThrottled: true)
                }
            }
        }
        
        let meta = nameResolver.metadata(for: symbol)
        let marketHint = ((meta?.marketName ?? "") + " " + (meta?.marketType ?? "")).uppercased()
        let isKosdaq = marketHint.contains("코스닥") || marketHint.contains("KOSDAQ")
        
        if scheduler.isSidecarBlocked(isKosdaq: isKosdaq) {
            let mLabel = isKosdaq ? "코스닥" : "코스피"
            return .blocked(
                reason: "🛡️ [" + mLabel + " 매도 사이드카(0s) 발동중] 거래소 사이드카 해제 전까지 신규 매수 진입 자동 보류",
                shouldLogThrottled: true
            )
        }
        
        if let svc = indexService {
            let check = svc.isMarketCrashGuardTriggered(
                marketHint: marketHint,
                basketAverageSentiment: averageBasketSentiment
            )
            if check.blocked {
                let pctText = String(format: "%+.2f%%", check.changePercent)
                return .blocked(
                    reason: "🛡️ [" + check.marketLabel + " 급락 경계(" + pctText + ")] 하락장 보호 가드로 신규 매수 진입 자동 보류",
                    shouldLogThrottled: true
                )
            }
        }
        
        let evaluation = cashOrderGuard.calculateSafeBuyQuantity(
            orderPrice: orderPrice,
            maxBudgetPerSymbol: maxBudgetPerSymbol,
            availableDeposit: availableDeposit
        )
        guard evaluation.quantity > 0 else {
            return .blocked(
                reason: evaluation.rejectionReason ?? "계좌 예수금 기준 한도 부족으로 매수 보류",
                shouldLogThrottled: true
            )
        }
        
        return .allowed(safeQuantity: evaluation.quantity)
    }
    
    /// 거래소 옵션 및 NXT 연장 세션 여부를 반영해 안전한 OrderRequest를 조립하는 헬퍼 메서드
    static func buildValidatedOrderRequest(
        symbol: String,
        side: OrderRequest.Side,
        orderType: OrderRequest.OrderType,
        quantity: Int,
        price: Int,
        isNXTExtendedSession: Bool
    ) async -> (request: OrderRequest?, rejectionMessage: String?) {
        let sysSettings = SystemSettingsStore.current
        if side == .buy && (sysSettings.exchangeOption == .nxt || isNXTExtendedSession) {
            let nxtSupported = await LocalStockMasterDatabase.shared.isNXTEnabled(for: symbol)
            if !nxtSupported {
                return (nil, "[NXT 안전가드] 넥스트레이드(NXT) 미지원 종목(nxtEnable != Y)이므로 주문이 차단되었습니다.")
            }
        }
        
        let req = OrderRequest(
            symbol: symbol,
            side: side,
            orderType: orderType,
            quantity: quantity,
            price: price,
            exchangeOption: sysSettings.exchangeOption,
            forceLimitOrder: isNXTExtendedSession
        )
        return (req, nil)
    }
}
