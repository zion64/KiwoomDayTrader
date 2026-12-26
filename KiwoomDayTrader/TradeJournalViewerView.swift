// ============================================================================
// 파일명: TradeJournalViewerView.swift
// 설명: 당일 및 누적 CSV 매매일지 통합 정량 성과(승률·손익비 Payoff Ratio·Profit Factor·MDD·기대값·누적손익곡선) 분석 뷰 모듈
// 변경이력:
// 1. 2026-12-25 16:43, 누적 실현손익, 매수·매도 총금액 및 건수, 승률, 손익비 요약 카드와 정렬 전환 뷰 제공
// 2. 2026-12-26 19:08, 누적 CSV 일지 통합 불러오기, 손익비(Payoff Ratio)·최대낙폭(MDD)·건당 기대값·누적손익 곡선 차트 추가
// 3. 2026-12-26 19:24, 상단 툴바 Picker에 .labelsHidden() 및 .fixedSize() 적용으로 세로 깨짐 라벨 제거
// ============================================================================

import SwiftUI

/// 정량 성과 분석 확장 지표 모델
private struct QuantitativeTradeAnalytics {
    let summary: TradePerformanceSummary
    let payoffRatio: Double
    let maxDrawdownAmount: Int
    let maxConsecutiveLosses: Int
    let expectancyPerTrade: Int
    let equityCurvePoints: [Int]
    
    static func analyze(records: [TradeExecutionRecord]) -> QuantitativeTradeAnalytics {
        let base = TradePerformanceSummary.calculate(from: records)
        let avgLossAbs = abs(base.averageLossPnL)
        let payoff: Double
        if avgLossAbs > 0 {
            payoff = Double(base.averageWinPnL) / Double(avgLossAbs)
        } else {
            payoff = base.averageWinPnL > 0 ? 9.99 : 0.0
        }
        
        var cumulative = 0
        var peak = 0
        var maxDD = 0
        var currentLossStreak = 0
        var maxLossStreak = 0
        var curve: [Int] = [0]
        
        let sortedSells = records
            .filter { $0.side == .sell }
            .sorted { $0.timestamp < $1.timestamp }
        
        for sell in sortedSells {
            let pnl = sell.realizedPnL ?? 0
            cumulative += pnl
            curve.append(cumulative)
            
            if cumulative > peak {
                peak = cumulative
            }
            let drawdown = peak - cumulative
            if drawdown > maxDD {
                maxDD = drawdown
            }
            
            if pnl < 0 {
                currentLossStreak += 1
                if currentLossStreak > maxLossStreak {
                    maxLossStreak = currentLossStreak
                }
            } else if pnl > 0 {
                currentLossStreak = 0
            }
        }
        
        let closedCount = sortedSells.count
        let expectancy = closedCount > 0 ? (base.totalRealizedPnL / closedCount) : 0
        
        return QuantitativeTradeAnalytics(
            summary: base,
            payoffRatio: payoff,
            maxDrawdownAmount: maxDD,
            maxConsecutiveLosses: maxLossStreak,
            expectancyPerTrade: expectancy,
            equityCurvePoints: curve
        )
    }
}

/// 앱 내부 실시간 및 누적 매매 일지 정량 성과 통계 뷰 구조체
struct TradeJournalViewerView: View {
    private enum SortDisplayMode: String, CaseIterable {
        case chronological = "전체 시간순"
        case groupedBySymbol = "종목별 시간순"
    }
    
    private enum AnalysisScopeMode: String, CaseIterable {
        case todayOnly = "당일 실시간"
        case cumulativeArchive = "누적 전체 (CSV 통합)"
    }
    
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var coordinator: AutoTradingCoordinator
    let isSimulationMode: Bool
    
    @State private var sortMode: SortDisplayMode = .chronological
    @State private var scopeMode: AnalysisScopeMode = .todayOnly
    @State private var archivedRecords: [TradeExecutionRecord] = []
    @State private var archivedFileCount: Int = 0
    @State private var isLoadingArchive: Bool = false
    
    private let archiveLoader = TradeJournalExporter()
    
    private var activeRecords: [TradeExecutionRecord] {
        switch scopeMode {
        case .todayOnly:
            return coordinator.executionRecords
        case .cumulativeArchive:
            let todayIDs = Set(coordinator.executionRecords.map { $0.id })
            let filteredArchive = archivedRecords.filter { !todayIDs.contains($0.id) }
            return (filteredArchive + coordinator.executionRecords).sorted { $0.timestamp < $1.timestamp }
        }
    }
    var body: some View {
        let analytics = QuantitativeTradeAnalytics.analyze(records: activeRecords)
        
        VStack(alignment: .leading, spacing: 0) {
            journalToolbar(summary: analytics.summary)
            Divider()
            
            VStack(spacing: 10) {
                performanceCardsBar(analytics: analytics)
                
                if analytics.equityCurvePoints.count >= 2 {
                    EquityCurveChartBar(
                        points: analytics.equityCurvePoints,
                        maxDrawdown: analytics.maxDrawdownAmount,
                        fontScale: fontScale
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            
            Divider()
            
            if activeRecords.isEmpty {
                emptyStateView
            } else {
                tableHeaderRow
                Divider()
                
                if sortMode == .chronological {
                    chronologicalTableView
                } else {
                    GroupedTradeJournalTableView(records: activeRecords)
                }
            }
        }
        .onChange(of: scopeMode) { _, newScope in
            if newScope == .cumulativeArchive {
                Task {
                    await reloadArchiveRecords()
                }
            }
        }
        .onChange(of: isSimulationMode) { _, _ in
            if scopeMode == .cumulativeArchive {
                Task {
                    await reloadArchiveRecords()
                }
            }
        }
    }
    
    private func reloadArchiveRecords() async {
        isLoadingArchive = true
        let result = await archiveLoader.loadHistoricalRecords(isSimulationMode: isSimulationMode)
        self.archivedRecords = result.records
        self.archivedFileCount = result.fileCount
        self.isLoadingArchive = false
    }
    
    private func journalToolbar(summary: TradePerformanceSummary) -> some View {
        HStack(spacing: 10) {
            Text("매매 일지 & 정량 성과 리포트")
                .scaledFont(size: 14, weight: .bold, scale: fontScale)
                .fixedSize()
            
            Picker("분석 범위", selection: $scopeMode) {
                ForEach(AnalysisScopeMode.allCases, id: \.self) { scope in
                    Text(scope.rawValue).tag(scope)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            
            Picker("보기 방식", selection: $sortMode) {
                ForEach(SortDisplayMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            
            if scopeMode == .cumulativeArchive {
                Text(isLoadingArchive ? "CSV 불러오는 중..." : "저장 일지 \(archivedFileCount)개 통합")
                    .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                    .foregroundColor(.accentColor)
                    .fixedSize()
            }
            
            Text("총 \(summary.totalExecutions)건 (매수 \(summary.buyCount) / 매도 \(summary.sellCount))")
                .scaledFont(size: 11, scale: fontScale)
                .foregroundColor(.secondary)
                .fixedSize()
            
            Spacer()
            
            if coordinator.lastExportedJournalURL != nil {
                Button {
                    coordinator.revealLastJournalInFinder()
                } label: {
                    Label("저장 폴더 열기", systemImage: "folder")
                        .scaledFont(size: 11, weight: .medium, scale: fontScale)
                }
                .buttonStyle(.bordered)
                .fixedSize()
            }
            
            Button {
                Task {
                    await coordinator.exportDailyJournal(isSimulation: isSimulationMode)
                    if scopeMode == .cumulativeArchive {
                        await reloadArchiveRecords()
                    }
                }
            } label: {
                Label("CSV 파일로 내보내기", systemImage: "square.and.arrow.down")
                    .scaledFont(size: 11, weight: .medium, scale: fontScale)
            }
            .buttonStyle(.borderedProminent)
            .disabled(coordinator.executionRecords.isEmpty)
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(Color(nsColor: .controlBackgroundColor))
    }
    private func performanceCardsBar(analytics: QuantitativeTradeAnalytics) -> some View {
        let summary = analytics.summary
        let columns = [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8)
        ]
        
        return LazyVGrid(columns: columns, spacing: 8) {
            statCard(
                title: "누적 실현손익 (세후추정)",
                value: CurrencyFormatter.formatSignedKRW(summary.totalRealizedPnL),
                subtitle: "평균 익절 +\(CurrencyFormatter.formatKRW(summary.averageWinPnL)) / 손절 \(CurrencyFormatter.formatKRW(summary.averageLossPnL))",
                color: pnlColor(Double(summary.totalRealizedPnL))
            )
            
            statCard(
                title: "매매 승률 (\(summary.winCount)승 \(summary.lossCount)패)",
                value: String(format: "%.1f%%", summary.winRate),
                subtitle: "총 청산 \(summary.winCount + summary.lossCount)회 기준",
                color: summary.winRate >= 50.0 ? .red : .primary
            )
            
            statCard(
                title: "손익비 (Payoff Ratio)",
                value: String(format: "%.2f : 1", analytics.payoffRatio),
                subtitle: String(format: "Profit Factor %.2f", summary.profitFactor),
                color: analytics.payoffRatio >= 1.2 ? .red : .primary
            )
            
            statCard(
                title: "최대낙폭 (MDD) · 연패",
                value: analytics.maxDrawdownAmount > 0 ? "-\(CurrencyFormatter.formatKRW(analytics.maxDrawdownAmount))" : "0원",
                subtitle: "최대 연속 손실 \(analytics.maxConsecutiveLosses)연패",
                color: analytics.maxDrawdownAmount > 0 ? .blue : .secondary
            )
            
            statCard(
                title: "1회 매매 기대값 (Expectancy)",
                value: CurrencyFormatter.formatSignedKRW(analytics.expectancyPerTrade),
                subtitle: "청산 1회당 평균 순기대수익",
                color: pnlColor(Double(analytics.expectancyPerTrade))
            )
            
            statCard(
                title: "Profit Factor (총이익/총손실)",
                value: String(format: "%.2f", summary.profitFactor),
                subtitle: summary.profitFactor >= 1.5 ? "우수 (1.5 이상)" : (summary.profitFactor >= 1.0 ? "양호 (손익분기 상회)" : "보완 필요"),
                color: summary.profitFactor >= 1.2 ? .red : .primary
            )
            
            statCard(
                title: "총 매수 체결금액 (\(summary.buyCount)건)",
                value: CurrencyFormatter.formatKRW(summary.totalBuyAmount),
                subtitle: "누적 진입 원금 합계",
                color: .red
            )
            
            statCard(
                title: "총 매도 체결금액 (\(summary.sellCount)건)",
                value: CurrencyFormatter.formatKRW(summary.totalSellAmount),
                subtitle: "누적 청산 회수금 합계",
                color: .blue
            )
        }
    }
    
    private var tableHeaderRow: some View {
        HStack(spacing: 8) {
            Text("체결시각").frame(width: 72 * fontScale, alignment: .leading)
            Text("종목명(코드)").frame(width: 115 * fontScale, alignment: .leading)
            Text("구분").frame(width: 44 * fontScale, alignment: .center)
            Text("수량").frame(width: 55 * fontScale, alignment: .trailing)
            Text("체결단가").frame(width: 75 * fontScale, alignment: .trailing)
            Text("실현손익").frame(width: 85 * fontScale, alignment: .trailing)
            Text("수익률").frame(width: 65 * fontScale, alignment: .trailing)
            Text("진입/청산 판단 사유").frame(maxWidth: .infinity, alignment: .leading)
        }
        .scaledFont(size: 11, weight: .bold, scale: fontScale)
        .foregroundColor(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor))
    }
    
    private var chronologicalTableView: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(activeRecords.reversed()) { record in
                    TradeExecutionRowView(record: record)
                    Divider()
                }
            }
        }
    }
    
    private var emptyStateView: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "doc.text.magnifyingglass")
                .scaledFont(size: 28, scale: fontScale)
                .foregroundColor(.secondary)
            Text(scopeMode == .todayOnly ? "아직 당일 체결된 매매 기록이 없습니다." : "저장된 누적 CSV 매매 일지가 없습니다.")
                .scaledFont(size: 13, scale: fontScale)
                .foregroundColor(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
    
    private func statCard(title: String, value: String, subtitle: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .scaledFont(size: 10, weight: .semibold, scale: fontScale)
                .foregroundColor(.secondary)
                .lineLimit(1)
            Text(value)
                .scaledFont(size: 12.5, weight: .bold, design: .monospaced, scale: fontScale)
                .foregroundColor(color)
                .lineLimit(1)
            Text(subtitle)
                .scaledFont(size: 9.5, design: .monospaced, scale: fontScale)
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.secondary.opacity(0.2), lineWidth: 1))
    }
    
    private func pnlColor(_ value: Double) -> Color {
        if value > 0.0001 { return .red }
        if value < -0.0001 { return .blue }
        return .primary
    }
}

/// 청산 횟수별 누적 실현손익 곡선(Equity Curve) 및 최대낙폭(MDD) 시각화 서브뷰
private struct EquityCurveChartBar: View {
    let points: [Int]
    let maxDrawdown: Int
    let fontScale: CGFloat
    
    var body: some View {
        let latest = points.last ?? 0
        let lineColor: Color = latest >= 0 ? .red : .blue
        
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("누적 실현손익 곡선 (Equity Curve · 청산 \(points.count - 1)회)")
                    .scaledFont(size: 10.5, weight: .bold, scale: fontScale)
                    .foregroundColor(.secondary)
                Spacer()
                Text("최대낙폭(MDD): -\(CurrencyFormatter.formatKRW(maxDrawdown))")
                    .scaledFont(size: 10.5, weight: .semibold, design: .monospaced, scale: fontScale)
                    .foregroundColor(maxDrawdown > 0 ? .blue : .secondary)
            }
            
            GeometryReader { geo in
                let minVal = min(0, points.min() ?? 0)
                let maxVal = max(0, points.max() ?? 0)
                let span = max(1, maxVal - minVal)
                let width = geo.size.width
                let height = geo.size.height
                let zeroY = height * (1.0 - CGFloat(0 - minVal) / CGFloat(span))
                
                ZStack {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: zeroY))
                        path.addLine(to: CGPoint(x: width, y: zeroY))
                    }
                    .stroke(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    
                    Path { path in
                        for (idx, val) in points.enumerated() {
                            let x = points.count > 1
                                ? width * CGFloat(idx) / CGFloat(points.count - 1)
                                : 0
                            let y = height * (1.0 - CGFloat(val - minVal) / CGFloat(span))
                            if idx == 0 {
                                path.move(to: CGPoint(x: x, y: y))
                            } else {
                                path.addLine(to: CGPoint(x: x, y: y))
                            }
                        }
                    }
                    .stroke(lineColor, lineWidth: 2)
                }
            }
            .frame(height: 54 * fontScale)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.secondary.opacity(0.2), lineWidth: 1))
    }
}
