// [블럭 1/1]
// ============================================================================
// 파일명: GroupedTradeJournalTableView.swift
// 설명: 당일 및 누적 체결 내역을 종목별로 그룹화하여 종목별 누적 실현손익·승패 요약 헤더와 함께 최신순(내림차순)으로 표시하는 뷰 모듈
// 변경이력:
// 1. 2026-12-25 16:02, 종목별 그룹화 시간순 체결 내역 테이블 뷰 초기 구현
// 2. 2026-12-27 18:10, 종목별 체결 내역 정렬 순서를 최신순(체결시각 내림차순)으로 변경
// ============================================================================

import SwiftUI

/// 종목별 그룹화 최신순 체결 내역 테이블 뷰 구조체
struct GroupedTradeJournalTableView: View {
    private struct SymbolTradeGroup: Identifiable {
        var id: String { symbol }
        let symbol: String
        let stockName: String
        let records: [TradeExecutionRecord]
        let totalPnL: Int
        let winCount: Int
        let closedCount: Int
    }
    
    @Environment(\.appFontScale) private var fontScale
    let records: [TradeExecutionRecord]
    
    var body: some View {
        let groups = buildSymbolGroups()
        
        ScrollView {
            LazyVStack(spacing: 14) {
                ForEach(groups) { group in
                    groupCardView(group)
                }
            }
            .padding(16)
        }
    }
    
    /// 개별 종목 그룹 카드(헤더 요약 + 최신순 체결 행 목록)를 렌더링하는 헬퍼 메서드
    private func groupCardView(_ group: SymbolTradeGroup) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(group.stockName)
                    .scaledFont(size: 13, weight: .bold, scale: fontScale)
                Text("(\(group.symbol))")
                    .scaledFont(size: 11, design: .monospaced, scale: fontScale)
                    .foregroundColor(.secondary)
                
                Text("체결 \(group.records.count)건 · 청산 \(group.closedCount)건 (\(group.winCount)승 \(group.closedCount - group.winCount)패)")
                    .scaledFont(size: 11, scale: fontScale)
                    .foregroundColor(.secondary)
                
                Spacer()
                
                Text("종목 실현손익:")
                    .scaledFont(size: 11, scale: fontScale)
                    .foregroundColor(.secondary)
                
                Text("\(group.totalPnL > 0 ? "+" : "")\(formatCurrency(group.totalPnL))원")
                    .scaledFont(size: 12, weight: .bold, design: .monospaced, scale: fontScale)
                    .foregroundColor(pnlColor(Double(group.totalPnL)))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(Color(nsColor: .controlBackgroundColor))
            
            Divider()
            
            ForEach(group.records) { record in
                TradeExecutionRowView(record: record)
                if record.id != group.records.last?.id {
                    Divider()
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
        )
    }
    
    /// 체결 기록 배열을 종목별로 묶고 각 종목 내부를 체결시각 내림차순(최신순)으로 정렬하는 내부 메서드
    private func buildSymbolGroups() -> [SymbolTradeGroup] {
        let groupedDict = Dictionary(grouping: records) { $0.symbol }
        
        return groupedDict.map { symbol, items in
            let reverseChronological = items.sorted { $0.timestamp > $1.timestamp }
            let stockName = reverseChronological.first?.stockName ?? symbol
            let sellItems = reverseChronological.filter { $0.side == .sell && $0.realizedPnL != nil }
            let pnls = sellItems.compactMap { $0.realizedPnL }
            let totalPnL = pnls.reduce(0, +)
            let winCount = pnls.filter { $0 > 0 }.count
            
            return SymbolTradeGroup(
                symbol: symbol,
                stockName: stockName,
                records: reverseChronological,
                totalPnL: totalPnL,
                winCount: winCount,
                closedCount: sellItems.count
            )
        }
        .sorted { $0.stockName < $1.stockName }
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
