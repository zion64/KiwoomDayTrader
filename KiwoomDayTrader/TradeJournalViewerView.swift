// ============================================================================
// 파일명: TradeJournalViewerView.swift
// 생성일시: 2026-12-25 16:43:00
// 설명: 누적 실현손익, 매수·매도 총금액 및 건수, 승률, 손익비 요약 카드와 [전체 시간순 / 종목별 시간순] 정렬 전환 뷰를 제공하는 리포트 모듈
// ============================================================================

import SwiftUI

/// 앱 내부 실시간 매매 일지 및 성과 통계 뷰 구조체
struct TradeJournalViewerView: View {
    private enum SortDisplayMode: String, CaseIterable {
        case chronological = "전체 시간순"
        case groupedBySymbol = "종목별 시간순"
    }
    
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var coordinator: AutoTradingCoordinator
    let isSimulationMode: Bool
    @State private var sortMode: SortDisplayMode = .chronological
    
    var body: some View {
        let summary = TradePerformanceSummary.calculate(from: coordinator.executionRecords)
        
        VStack(alignment: .leading, spacing: 0) {
            journalToolbar(summary: summary)
            Divider()
            
            performanceCardsBar(summary: summary)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            
            Divider()
            
            if coordinator.executionRecords.isEmpty {
                emptyStateView
            } else {
                tableHeaderRow
                Divider()
                
                if sortMode == .chronological {
                    chronologicalTableView
                } else {
                    GroupedTradeJournalTableView(records: coordinator.executionRecords)
                }
            }
        }
    }
    
    private func journalToolbar(summary: TradePerformanceSummary) -> some View {
        HStack(spacing: 10) {
            Text("당일 매매 일지 및 실현손익 리포트")
                .scaledFont(size: 14, weight: .bold, scale: fontScale)
            
            Picker("보기 방식", selection: $sortMode) {
                ForEach(SortDisplayMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 210)
            
            Text("총 체결 \(summary.totalExecutions)건 (매수 \(summary.buyCount) / 매도 \(summary.sellCount))")
                .scaledFont(size: 11, scale: fontScale)
                .foregroundColor(.secondary)
            
            Spacer()
            
            if coordinator.lastExportedJournalURL != nil {
                Button {
                    coordinator.revealLastJournalInFinder()
                } label: {
                    Label("저장 폴더 열기", systemImage: "folder")
                        .scaledFont(size: 11, weight: .medium, scale: fontScale)
                }
                .buttonStyle(.bordered)
            }
            
            Button {
                Task {
                    await coordinator.exportDailyJournal(isSimulation: isSimulationMode)
                }
            } label: {
                Label("CSV 파일로 내보내기", systemImage: "square.and.arrow.down")
                    .scaledFont(size: 11, weight: .medium, scale: fontScale)
            }
            .buttonStyle(.borderedProminent)
            .disabled(coordinator.executionRecords.isEmpty)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor))
    }
    
    private func performanceCardsBar(summary: TradePerformanceSummary) -> some View {
        let columns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]
        
        return LazyVGrid(columns: columns, spacing: 10) {
            statCard(
                title: "누적 실현손익 (세후추정)",
                value: "\(summary.totalRealizedPnL > 0 ? "+" : "")\(formatCurrency(summary.totalRealizedPnL))원",
                color: pnlColor(Double(summary.totalRealizedPnL))
            )
            
            statCard(
                title: "당일 총 매수금액 (\(summary.buyCount)건)",
                value: "\(formatCurrency(summary.totalBuyAmount))원",
                color: .red
            )
            
            statCard(
                title: "당일 총 매도금액 (\(summary.sellCount)건)",
                value: "\(formatCurrency(summary.totalSellAmount))원",
                color: .blue
            )
            
            statCard(
                title: "매매 승률 (\(summary.winCount)승 \(summary.lossCount)패)",
                value: String(format: "%.1f%%", summary.winRate),
                color: summary.winRate >= 50.0 ? .red : .primary
            )
            
            statCard(
                title: "손익비 (Profit Factor)",
                value: String(format: "%.2f", summary.profitFactor),
                color: summary.profitFactor >= 1.2 ? .red : .primary
            )
            
            statCard(
                title: "평균 익절 / 평균 손절",
                value: "+\(formatCurrency(summary.averageWinPnL)) / \(formatCurrency(summary.averageLossPnL))",
                color: .primary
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
                ForEach(coordinator.executionRecords.reversed()) { record in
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
            Text("아직 체결된 매매 기록이 없습니다.")
                .scaledFont(size: 13, scale: fontScale)
                .foregroundColor(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
    
    /// 성과 요약 카드를 생성하는 헬퍼 메서드
    private func statCard(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .scaledFont(size: 10, scale: fontScale)
                .foregroundColor(.secondary)
                .lineLimit(1)
            Text(value)
                .scaledFont(size: 12, weight: .bold, design: .monospaced, scale: fontScale)
                .foregroundColor(color)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.secondary.opacity(0.2), lineWidth: 1))
    }
    
    private func pnlColor(_ value: Double) -> Color {
        if value > 0.0001 { return .red }
        if value < -0.0001 { return .blue }
        return .primary
    }
    
    private func formatCurrency(_ amount: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: amount)) ?? "\(amount)"
    }
}
