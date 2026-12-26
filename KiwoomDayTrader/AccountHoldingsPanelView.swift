// ============================================================================
// 파일명: AccountHoldingsPanelView.swift
// 생성일시: 2026-12-26 09:32:00
// 설명: 계좌 잔고 및 실시간 평가손익 요약과 최대 4개 종목 높이로 고정된 스크롤 가능한 보유 종목 리스트 패널 모듈
// ============================================================================

import SwiftUI

/// 계좌 예수금, 당일 총 실현손익(수익률) 및 보유 종목 리스트(4개 높이 고정 + 스크롤) 패널 뷰 구조체
struct AccountHoldingsPanelView: View {
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var coordinator: AutoTradingCoordinator
    let isCredentialsValid: Bool
    
    var body: some View {
        let summary = coordinator.accountSummary
        let perf = TradePerformanceSummary.calculate(from: coordinator.executionRecords)
        let dailyPnL = perf.totalRealizedPnL
        let capitalBase = summary.depositAmount + summary.totalPurchaseAmount
        let dailyReturnRate: Double = capitalBase > 0 ? (Double(dailyPnL) / Double(capitalBase)) * 100.0 : 0.0
        let holdingsViewportHeight: CGFloat = 152 * fontScale
        
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("계좌 잔고 및 실시간 평가손익")
                    .scaledFont(size: 14, weight: .bold, scale: fontScale)
                
                if !summary.holdings.isEmpty {
                    Text("(\(summary.holdings.count)종목 보유)")
                        .scaledFont(size: 12, weight: .semibold, design: .monospaced, scale: fontScale)
                        .foregroundColor(.accentColor)
                }
                
                Spacer()
                
                Button {
                    Task {
                        await coordinator.refreshAccountSummary()
                    }
                } label: {
                    HStack(spacing: 4) {
                        if coordinator.isRefreshingAccount {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .scaledFont(size: 11, scale: fontScale)
                        }
                        Text("잔고 새로고침")
                            .scaledFont(size: 11, weight: .medium, scale: fontScale)
                    }
                }
                .buttonStyle(.bordered)
                .disabled(!isCredentialsValid || coordinator.isRefreshingAccount)
            }
            
            HStack(spacing: 12) {
                summaryBox(
                    title: "주문가능 예수금",
                    value: formatCurrency(summary.depositAmount),
                    valueColor: .primary
                )
                summaryBox(
                    title: "총 평가금액",
                    value: formatCurrency(summary.liveTotalEvaluationAmount),
                    valueColor: .primary
                )
                summaryBox(
                    title: "실시간 평가손익",
                    value: formatSignedCurrency(summary.liveTotalProfitLossAmount),
                    valueColor: summary.liveTotalProfitLossAmount >= 0 ? .red : .blue
                )
                summaryBox(
                    title: "총 수익률",
                    value: String(format: "%+.2f%%", summary.liveTotalProfitLossRate),
                    valueColor: summary.liveTotalProfitLossRate >= 0 ? .red : .blue
                )
                summaryBox(
                    title: "당일 총 실현손익",
                    value: formatSignedCurrency(dailyPnL),
                    valueColor: dailyPnL >= 0 ? .red : .blue
                )
                summaryBox(
                    title: "당일 총 실현수익률",
                    value: String(format: "%+.2f%%", dailyReturnRate),
                    valueColor: dailyReturnRate >= 0 ? .red : .blue
                )
            }
            
            if summary.holdings.isEmpty {
                Text("현재 보유 중인 종목이 없습니다.")
                    .scaledFont(size: 12, scale: fontScale)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, minHeight: holdingsViewportHeight, alignment: .center)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 6) {
                        ForEach(summary.holdings) { holding in
                            holdingRowView(holding)
                        }
                    }
                    .padding(.trailing, 4)
                }
                .frame(height: holdingsViewportHeight)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
    }
    
    private func summaryBox(title: String, value: String, valueColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .scaledFont(size: 11, scale: fontScale)
                .foregroundColor(.secondary)
            Text(value)
                .scaledFont(size: 14, weight: .bold, design: .monospaced, scale: fontScale)
                .foregroundColor(valueColor)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
    }
    
    private func holdingRowView(_ holding: HoldingPosition) -> some View {
        let pnlColor: Color = holding.profitLossAmount >= 0 ? .red : .blue
        let itemReturnRate: Double = holding.totalPurchaseAmount > 0
            ? (Double(holding.profitLossAmount) / Double(holding.totalPurchaseAmount)) * 100.0
            : 0.0
        
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(holding.symbolName)
                    .scaledFont(size: 13, weight: .semibold, scale: fontScale)
                Text(holding.symbol)
                    .scaledFont(size: 10, design: .monospaced, scale: fontScale)
                    .foregroundColor(.secondary)
            }
            .frame(width: 140, alignment: .leading)
            
            Spacer()
            
            metricColumn(title: "보유수량", value: "\(holding.quantity)주", color: .primary)
            metricColumn(title: "매수평균가", value: formatCurrency(holding.averageBuyPrice), color: .primary)
            metricColumn(title: "현재가", value: formatCurrency(holding.currentPrice), color: pnlColor)
            metricColumn(title: "평가손익", value: formatSignedCurrency(holding.profitLossAmount), color: pnlColor)
            metricColumn(
                title: "수익률",
                value: String(format: "%+.2f%%", itemReturnRate),
                color: pnlColor
            )
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
    }
    
    private func metricColumn(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(title)
                .scaledFont(size: 10, scale: fontScale)
                .foregroundColor(.secondary)
            Text(value)
                .scaledFont(size: 12, weight: .semibold, design: .monospaced, scale: fontScale)
                .foregroundColor(color)
        }
        .frame(minWidth: 90, alignment: .trailing)
    }
    
    private func formatCurrency(_ amount: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let formatted = formatter.string(from: NSNumber(value: amount)) ?? "\(amount)"
        return "\(formatted)원"
    }
    
    private func formatSignedCurrency(_ amount: Int) -> String {
        let sign = amount > 0 ? "+" : ""
        return "\(sign)\(formatCurrency(amount))"
    }
}
