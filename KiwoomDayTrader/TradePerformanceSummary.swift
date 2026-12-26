// ============================================================================
// 파일명: TradePerformanceSummary.swift
// 생성일시: 2026-12-25 16:43:00
// 설명: 당일 체결 내역으로부터 총 매수·매도 건수 및 금액, 승률, 손익비, 누적 실현손익을 산출하는 도메인 모델 모듈
// ============================================================================

import Foundation

/// 당일 매매 성과 통계 요약 도메인 모델
nonisolated struct TradePerformanceSummary: Sendable {
    let totalExecutions: Int
    let buyCount: Int
    let totalBuyAmount: Int
    let sellCount: Int
    let totalSellAmount: Int
    let closedTradeCount: Int
    let winCount: Int
    let lossCount: Int
    let totalRealizedPnL: Int
    let totalClosedBuyPrincipal: Int
    let averageWinPnL: Int
    let averageLossPnL: Int
    
    var winRate: Double {
        guard closedTradeCount > 0 else { return 0.0 }
        return (Double(winCount) / Double(closedTradeCount)) * 100.0
    }
    
    var totalRealizedReturnRate: Double {
        guard totalClosedBuyPrincipal > 0 else { return 0.0 }
        return (Double(totalRealizedPnL) / Double(totalClosedBuyPrincipal)) * 100.0
    }
    
    var profitFactor: Double {
        let totalProfit = Double(winCount * averageWinPnL)
        let totalLoss = Double(abs(lossCount * averageLossPnL))
        guard totalLoss > 0 else { return totalProfit > 0 ? 99.99 : 0.0 }
        return totalProfit / totalLoss
    }
    
    /// 체결 기록 리스트를 분석하여 매수·매도 총액, 건수 및 성과 통계 객체를 생성하는 정적 팩토리 메서드
    static func calculate(from records: [TradeExecutionRecord]) -> TradePerformanceSummary {
        let buyRecords = records.filter { $0.side == .buy }
        let sellRecords = records.filter { $0.side == .sell }
        
        let buySum = buyRecords.reduce(0) { $0 + ($1.price * $1.quantity) }
        let sellSum = sellRecords.reduce(0) { $0 + ($1.price * $1.quantity) }
        
        let closedRecords = sellRecords.filter { $0.realizedPnL != nil }
        let pnls = closedRecords.compactMap { $0.realizedPnL }
        
        let closedPrincipal = closedRecords.reduce(0) { partial, item in
            let avgBuy = item.entryAveragePrice ?? 0
            return partial + (avgBuy * item.quantity)
        }
        
        let wins = pnls.filter { $0 > 0 }
        let losses = pnls.filter { $0 <= 0 }
        
        let totalPnL = pnls.reduce(0, +)
        let avgWin = wins.isEmpty ? 0 : wins.reduce(0, +) / wins.count
        let avgLoss = losses.isEmpty ? 0 : losses.reduce(0, +) / losses.count
        
        return TradePerformanceSummary(
            totalExecutions: records.count,
            buyCount: buyRecords.count,
            totalBuyAmount: buySum,
            sellCount: sellRecords.count,
            totalSellAmount: sellSum,
            closedTradeCount: closedRecords.count,
            winCount: wins.count,
            lossCount: losses.count,
            totalRealizedPnL: totalPnL,
            totalClosedBuyPrincipal: closedPrincipal,
            averageWinPnL: avgWin,
            averageLossPnL: avgLoss
        )
    }
}
