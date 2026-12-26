// ============================================================================
// 파일명: TradeExecutionRowView.swift
// 생성일시: 2026-12-25 16:02:00
// 설명: 매매 일지 테이블의 개별 매수·매도 체결 내역 행(시각, 종목명, 구분, 수량, 단가, 실현손익, 수익률, 판단사유)을 렌더링하는 뷰 모듈
// ============================================================================

import SwiftUI

/// 매매 일지 단일 체결 내역 행(Row) 뷰 구조체
struct TradeExecutionRowView: View {
    @Environment(\.appFontScale) private var fontScale
    let record: TradeExecutionRecord
    
    var body: some View {
        let isBuy = record.side == .buy
        let pnl = record.realizedPnL ?? 0
        let rate = record.realizedReturnRate ?? 0.0
        
        HStack(spacing: 8) {
            Text(formatTime(record.timestamp))
                .scaledFont(size: 11, design: .monospaced, scale: fontScale)
                .foregroundColor(.secondary)
                .frame(width: 72 * fontScale, alignment: .leading)
            
            VStack(alignment: .leading, spacing: 1) {
                Text(record.stockName)
                    .scaledFont(size: 12, weight: .bold, scale: fontScale)
                    .lineLimit(1)
                Text(record.symbol)
                    .scaledFont(size: 10, design: .monospaced, scale: fontScale)
                    .foregroundColor(.secondary)
            }
            .frame(width: 115 * fontScale, alignment: .leading)
            
            Text(isBuy ? "매수" : "매도")
                .scaledFont(size: 11, weight: .bold, scale: fontScale)
                .foregroundColor(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(isBuy ? Color.red : Color.blue))
                .frame(width: 44 * fontScale, alignment: .center)
            
            Text("\(formatCurrency(record.quantity))주")
                .scaledFont(size: 11, design: .monospaced, scale: fontScale)
                .frame(width: 55 * fontScale, alignment: .trailing)
            
            Text(formatCurrency(record.price))
                .scaledFont(size: 11, design: .monospaced, scale: fontScale)
                .frame(width: 75 * fontScale, alignment: .trailing)
            
            Group {
                if isBuy {
                    Text("-")
                        .foregroundColor(.secondary)
                } else {
                    Text("\(pnl > 0 ? "+" : "")\(formatCurrency(pnl))")
                        .fontWeight(.bold)
                        .foregroundColor(pnlColor(Double(pnl)))
                }
            }
            .scaledFont(size: 11, design: .monospaced, scale: fontScale)
            .frame(width: 85 * fontScale, alignment: .trailing)
            
            Group {
                if isBuy {
                    Text("-")
                        .foregroundColor(.secondary)
                } else {
                    Text(String(format: "%+.2f%%", rate))
                        .fontWeight(.bold)
                        .foregroundColor(pnlColor(rate))
                }
            }
            .scaledFont(size: 11, design: .monospaced, scale: fontScale)
            .frame(width: 65 * fontScale, alignment: .trailing)
            
            Text(record.reason)
                .scaledFont(size: 11, scale: fontScale)
                .foregroundColor(.primary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
    }
    
    /// 국내주식 기준 수익(빨간색), 손실(파란색), 보합(기본색) 색상을 반환하는 헬퍼 메서드
    private func pnlColor(_ value: Double) -> Color {
        if value > 0.0001 { return .red }
        if value < -0.0001 { return .blue }
        return .primary
    }
    
    /// 정수를 천 단위 콤마 문자열로 포맷팅하는 헬퍼 메서드
    private func formatCurrency(_ amount: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: amount)) ?? "\(amount)"
    }
    
    /// 체결 시각을 시:분:초 문자열로 포맷팅하는 헬퍼 메서드
    private func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }
}
