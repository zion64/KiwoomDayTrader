// ============================================================================
// 파일명: AccountHoldingsPanelView.swift
// 설명: 보유 종목 테이블 및 당일 성과 카드에서 현재 거래소(KRX/NXT/SOR)별 왕복 거래비용률을 반영해 추정거래비용을 산출하고 0종목 시에도 헤더·고정 높이를 유지하는 모듈
// 변경이력:
// 1. 2026-12-26 16:43, 보유 종목 행에 매수금액·평가금액·추정거래비용 컬럼 추가
// 2. 2026-12-26 18:24, 보유 종목 개별 라벨을 제거하고 테이블 최상단 고정 컬럼 헤더 추가 및 종목명(종목코드) 괄호 병기
// 3. 2026-12-27 15:30, 시스템 설정의 KRX 및 NXT(메이커/테이커) 왕복 거래비용률을 반영해 추정거래비용 산출
// 4. 2026-12-28 00:31, 보유 중인 종목이 없을 때도 컬럼 헤더 및 상단 보유종목 배지를 상시 표시하여 매수·매도 시 전체 창 흔들림 방지
// 5. 2027-01-01 11:24, Copilot SDK (VS Code) - 블럭 번호 주석 제거
// 6. 2027-01-01 11:26, Copilot SDK (VS Code) - 함수 파라미터 설명 및 타입 추가
// ============================================================================

import SwiftUI

/// 계좌잔고 카드, 당일 성과 카드 및 보유 종목 테이블 뷰 구조체
struct AccountHoldingsPanelView: View {
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var coordinator: AutoTradingCoordinator
    let isCredentialsValid: Bool
    
    private var currentActiveCostRate: Double {
        let sys = SystemSettingsStore.current
        return TradeCostCalculator.effectiveRoundTripCostRate(
            exchange: sys.exchangeOption,
            isMakerLimitOrder: true,
            krxPercent: sys.roundTripCostPercent,
            nxtMakerPercent: sys.nxtMakerRoundTripCostPercent,
            nxtTakerPercent: sys.nxtTakerRoundTripCostPercent
        )
    }
    
    var body: some View {
        let summary = coordinator.accountSummary
        let perf = TradePerformanceSummary.calculate(from: coordinator.executionRecords)
        let dailyPnL = perf.totalRealizedPnL
        let dailyCost = computeTotalTradingCost(from: coordinator.executionRecords)
        let accountOperatingReturnRate = computeAccountOperatingReturnRate(summary: summary, netPnL: dailyPnL)
        let tradingRealizedReturnRate = computeTradingRealizedReturnRate(from: coordinator.executionRecords, netPnL: dailyPnL)
        let holdingsViewportHeight: CGFloat = 132 * fontScale
        
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("계좌 잔고 및 실시간 평가손익")
                    .scaledFont(size: 14, weight: .bold, scale: fontScale)
                
                Text("(\(summary.holdings.count)종목 보유)")
                    .scaledFont(size: 12, weight: .semibold, design: .monospaced, scale: fontScale)
                    .foregroundColor(summary.holdings.isEmpty ? .secondary : .accentColor)
                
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
            
            HStack(alignment: .top, spacing: 12) {
                accountBalanceCard(summary: summary)
                    .frame(maxWidth: .infinity)
                
                dailyPerformanceCard(
                    dailyPnL: dailyPnL,
                    accountOperatingRate: accountOperatingReturnRate,
                    tradingRealizedRate: tradingRealizedReturnRate,
                    dailyCost: dailyCost
                )
                .frame(maxWidth: .infinity)
            }
            
            VStack(spacing: 4) {
                holdingsTableHeaderView
                
                if summary.holdings.isEmpty {
                    Text("현재 보유 중인 종목이 없습니다.")
                        .scaledFont(size: 12, scale: fontScale)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: holdingsViewportHeight, alignment: .center)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(spacing: 4) {
                            ForEach(summary.holdings) { holding in
                                holdingRowView(holding)
                            }
                        }
                    }
                    .frame(height: holdingsViewportHeight)
                }
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
    }

        /// 엑셀 테이블 스타일의 보유 종목 최상단 고정 컬럼 헤더 행
        private var holdingsTableHeaderView: some View {
            HStack(spacing: 10) {
                Text("종목명 (코드)")
                    .scaledFont(size: 10.5, weight: .bold, scale: fontScale)
                    .foregroundColor(.secondary)
                    .frame(width: 170 * fontScale, alignment: .leading)
                
                Spacer(minLength: 4)
                
                headerCell(title: "보유수량", width: 66)
                headerCell(title: "매수평균가", width: 92)
                headerCell(title: "현재가", width: 92)
                headerCell(title: "매수금액", width: 106)
                headerCell(title: "평가금액", width: 106)
                headerCell(title: "추정거래비용", width: 86)
                headerCell(title: "평가손익", width: 98)
                headerCell(title: "수익률", width: 68)
            }
            .padding(.vertical, 6)
            .padding(.leading, 12)
            .padding(.trailing, 18)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.12)))
        }
        
        /// 표 머리글의 텍스트 셀을 구성하는 메서드
        /// - Parameters:
        ///   - title: `String`, 머리글에 표시할 항목명.
        ///   - width: `CGFloat`, 셀의 기준 너비.
        private func headerCell(title: String, width: CGFloat) -> some View {
            Text(title)
                .scaledFont(size: 10.5, weight: .bold, scale: fontScale)
                .foregroundColor(.secondary)
                .lineLimit(1)
                .frame(width: width * fontScale, alignment: .trailing)
        }
        
        /// 첫 번째 수평 카드: [계좌잔고] (주문가능 예수금, 총 평가금액, 평가손익, 수익률)
        /// - Parameter summary: `AccountSummary`, 계좌 잔고 및 평가 지표를 표시할 요약 데이터.
        private func accountBalanceCard(summary: AccountSummary) -> some View {
            let evalPnL = summary.liveTotalProfitLossAmount
            let evalRate = summary.liveTotalProfitLossRate
            let pnlColor: Color = evalPnL > 0 ? .red : (evalPnL < 0 ? .blue : .primary)
            
            return VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "building.columns.fill")
                        .scaledFont(size: 11, scale: fontScale)
                        .foregroundColor(.accentColor)
                    Text("계좌잔고")
                        .scaledFont(size: 12, weight: .bold, scale: fontScale)
                    Spacer()
                }
                
                Divider()
                
                HStack(spacing: 10) {
                    metricCell(
                        title: "주문가능 예수금",
                        value: CurrencyFormatter.formatKRW(summary.depositAmount),
                        valueColor: .primary
                    )
                    metricCell(
                        title: "총 평가금액",
                        value: CurrencyFormatter.formatKRW(summary.liveTotalEvaluationAmount),
                        valueColor: .primary
                    )
                    metricCell(
                        title: "평가손익",
                        value: CurrencyFormatter.formatSignedKRW(evalPnL),
                        valueColor: pnlColor
                    )
                    metricCell(
                        title: "수익률",
                        value: String(format: "%+.2f%%", evalRate),
                        valueColor: pnlColor
                    )
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
            )
        }

        /// 두 번째 수평 카드: [당일 성과] (당일 총 실현손익, 계좌 운용 수익률, 매매수익률(실현수익률), 거래비용(세금+수수료))
        /// - Parameters:
        ///   - dailyPnL: `Int`, 당일 실현손익 금액.
        ///   - accountOperatingRate: `Double`, 계좌 운용 기준 수익률(%).
        ///   - tradingRealizedRate: `Double`, 매매 기준 실현 수익률(%).
        ///   - dailyCost: `Int`, 당일 추정 거래비용 금액.
        private func dailyPerformanceCard(
            dailyPnL: Int,
            accountOperatingRate: Double,
            tradingRealizedRate: Double,
            dailyCost: Int
        ) -> some View {
            let pnlColor: Color = dailyPnL > 0 ? .red : (dailyPnL < 0 ? .blue : .primary)
            
            return VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "chart.line.uptrend.xyaxis")
                        .scaledFont(size: 11, scale: fontScale)
                        .foregroundColor(.orange)
                    Text("당일 성과")
                        .scaledFont(size: 12, weight: .bold, scale: fontScale)
                    Spacer()
                }
                
                Divider()
                
                HStack(spacing: 10) {
                    metricCell(
                        title: "당일 총 실현손익",
                        value: CurrencyFormatter.formatSignedKRW(dailyPnL),
                        valueColor: pnlColor
                    )
                    metricCell(
                        title: "계좌 운용 수익률",
                        value: String(format: "%+.2f%%", accountOperatingRate),
                        valueColor: pnlColor
                    )
                    metricCell(
                        title: "매매수익률(실현수익률)",
                        value: String(format: "%+.2f%%", tradingRealizedRate),
                        valueColor: pnlColor
                    )
                    metricCell(
                        title: "거래비용(세금+수수료)",
                        value: CurrencyFormatter.formatKRW(dailyCost),
                        valueColor: .secondary
                    )
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
            )
        }
        
        /// 제목과 값을 색상으로 구분해 표시하는 지표 셀을 구성하는 메서드
        /// - Parameters:
        ///   - title: `String`, 지표 제목.
        ///   - value: `String`, 표시할 지표 값.
        ///   - valueColor: `Color`, 값 텍스트에 적용할 색상.
        private func metricCell(title: String, value: String, valueColor: Color) -> some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .scaledFont(size: 10.5, scale: fontScale)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Text(value)
                    .scaledFont(size: 13, weight: .bold, design: .monospaced, scale: fontScale)
                    .foregroundColor(valueColor)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        
        /// 매도 체결 기록의 거래비용 추정 합계를 계산하는 메서드
        /// - Parameter records: `[TradeExecutionRecord]`, 거래비용을 계산할 체결 기록 목록.
        private func computeTotalTradingCost(from records: [TradeExecutionRecord]) -> Int {
            let rate = currentActiveCostRate
            var totalCost = 0
            for rec in records where rec.side == .sell {
                let grossSell = rec.price * rec.quantity
                totalCost += Int(Double(grossSell) * rate)
            }
            return totalCost
        }
        
        /// 계좌 운용 기준 실현 수익률을 계산하는 메서드
        /// - Parameters:
        ///   - summary: `AccountSummary`, 운용 자본을 산출할 계좌 요약 데이터.
        ///   - netPnL: `Int`, 수익률 계산에 사용할 손익 금액.
        private func computeAccountOperatingReturnRate(summary: AccountSummary, netPnL: Int) -> Double {
            let totalCapital = summary.depositAmount + summary.totalPurchaseAmount
            guard totalCapital > 0 else { return 0.0 }
            return (Double(netPnL) / Double(totalCapital)) * 100.0
        }
        
        /// 매도 체결의 매입 원가를 기준으로 실현 수익률을 계산하는 메서드
        /// - Parameters:
        ///   - records: `[TradeExecutionRecord]`, 매입 원가 계산에 사용할 체결 기록 목록.
        ///   - netPnL: `Int`, 수익률 계산에 사용할 손익 금액.
        private func computeTradingRealizedReturnRate(from records: [TradeExecutionRecord], netPnL: Int) -> Double {
            var closedCostBasis = 0
            for rec in records where rec.side == .sell {
                let avgBuy = rec.entryAveragePrice ?? 0
                closedCostBasis += avgBuy * rec.quantity
            }
            guard closedCostBasis > 0 else { return 0.0 }
            return (Double(netPnL) / Double(closedCostBasis)) * 100.0
        }
        
        /// 보유 종목의 수량·가격·손익을 한 행으로 표시하는 뷰를 구성하는 메서드
        /// - Parameter holding: `HoldingPosition`, 화면에 표시할 보유 종목 정보.
        private func holdingRowView(_ holding: HoldingPosition) -> some View {
            let pnlColor: Color = holding.profitLossAmount >= 0 ? .red : .blue
            let purchaseAmount = holding.totalPurchaseAmount > 0
                ? holding.totalPurchaseAmount
                : (holding.averageBuyPrice * holding.quantity)
            let evaluationAmount = holding.currentPrice * holding.quantity
            let estimatedCost = Int(Double(evaluationAmount) * currentActiveCostRate)
            let itemReturnRate: Double = purchaseAmount > 0
                ? (Double(holding.profitLossAmount) / Double(purchaseAmount)) * 100.0
                : 0.0
            
            return HStack(spacing: 10) {
                HStack(spacing: 4) {
                    Text(holding.symbolName)
                        .scaledFont(size: 12.5, weight: .semibold, scale: fontScale)
                        .lineLimit(1)
                    Text("(\(holding.symbol))")
                        .scaledFont(size: 11, design: .monospaced, scale: fontScale)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                .frame(width: 170 * fontScale, alignment: .leading)
                
                Spacer(minLength: 4)
                
                valueCell(value: "\(CurrencyFormatter.formatDecimal(holding.quantity))주", color: .primary, width: 66)
                valueCell(value: CurrencyFormatter.formatKRW(holding.averageBuyPrice), color: .primary, width: 92)
                valueCell(value: CurrencyFormatter.formatKRW(holding.currentPrice), color: pnlColor, width: 92)
                valueCell(value: CurrencyFormatter.formatKRW(purchaseAmount), color: .primary, width: 106)
                valueCell(value: CurrencyFormatter.formatKRW(evaluationAmount), color: pnlColor, width: 106)
                valueCell(value: CurrencyFormatter.formatKRW(estimatedCost), color: .secondary, width: 86)
                valueCell(value: CurrencyFormatter.formatSignedKRW(holding.profitLossAmount), color: pnlColor, width: 98)
                valueCell(
                    value: String(format: "%+.2f%%", itemReturnRate),
                    color: pnlColor,
                    width: 68
                )
            }
            .padding(.vertical, 6)
            .padding(.leading, 12)
            .padding(.trailing, 18)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
        }
        
        /// 보유 종목 표의 값을 지정한 색상과 너비로 표시하는 셀을 구성하는 메서드
        /// - Parameters:
        ///   - value: `String`, 셀에 표시할 값.
        ///   - color: `Color`, 값 텍스트에 적용할 색상.
        ///   - width: `CGFloat`, 셀의 기준 너비.
        private func valueCell(value: String, color: Color, width: CGFloat) -> some View {
            Text(value)
                .scaledFont(size: 12, weight: .semibold, design: .monospaced, scale: fontScale)
                .foregroundColor(color)
                .lineLimit(1)
                .frame(width: width * fontScale, alignment: .trailing)
        }
    }

