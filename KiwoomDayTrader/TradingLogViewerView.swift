// ============================================================================
// 파일명: TradingLogViewerView.swift
// 생성일시: 2026-12-25 15:46:00
// 설명: 실시간 시그널·주문 체결 로그 표시 및 당일 매매 일지 CSV 내보내기·Finder 열기 버튼을 제공하는 로그 뷰어 모듈
// ============================================================================

import SwiftUI

/// 실시간 시그널 및 매매 이벤트 로그 뷰어 구조체
struct TradingLogViewerView: View {
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var coordinator: AutoTradingCoordinator
    @ObservedObject var nameResolver: StockNameResolver
    let isSimulationMode: Bool
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("실시간 시그널 및 주문 체결 로그")
                    .scaledFont(size: 14, weight: .bold, scale: fontScale)
                
                Text("체결 \(coordinator.executionRecords.count)건")
                    .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                    .foregroundColor(.green)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.green.opacity(0.12)))
                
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
                    Label("CSV 일지 저장", systemImage: "square.and.arrow.down")
                        .scaledFont(size: 11, weight: .medium, scale: fontScale)
                }
                .buttonStyle(.bordered)
                .disabled(coordinator.executionRecords.isEmpty)
                
                Text("로그 \(coordinator.logs.count)건")
                    .scaledFont(size: 11, scale: fontScale)
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(Color(nsColor: .controlBackgroundColor))
            
            Divider()
            
            if coordinator.logs.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "waveform.path.ecg")
                        .scaledFont(size: 28, scale: fontScale)
                        .foregroundColor(.secondary)
                    Text("수신된 이벤트 로그가 없습니다. '자동매매 시작'을 눌러 가동하세요.")
                        .scaledFont(size: 13, scale: fontScale)
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                List(coordinator.logs) { entry in
                    logRowView(entry)
                }
                .listStyle(.inset)
            }
        }
    }
    
    /// 개별 로그 항목 행(Row) 뷰를 구성하는 헬퍼 메서드
    private func logRowView(_ entry: TradingLogEntry) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(formatTimestamp(entry.timestamp))
                .scaledFont(size: 11, design: .monospaced, scale: fontScale)
                .foregroundColor(.secondary)
            
            Text(entry.level.rawValue)
                .scaledFont(size: 10, weight: .bold, design: .monospaced, scale: fontScale)
                .foregroundColor(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(logLevelColor(entry.level)))
            
            if let symbol = entry.symbol {
                Text("[\(nameResolver.formattedTitle(for: symbol))]")
                    .scaledFont(size: 11, weight: .bold, design: .monospaced, scale: fontScale)
            }
            
            Text(entry.message)
                .scaledFont(size: 13, scale: fontScale)
                .lineLimit(2)
            
            Spacer()
        }
        .padding(.vertical, 2)
    }
    
    /// 로그 등급별 배지 색상을 반환하는 헬퍼 메서드
    private func logLevelColor(_ level: TradingLogEntry.Level) -> Color {
        switch level {
        case .info: return .blue
        case .signal: return .purple
        case .trade: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }
    
    /// 로그 발생 시각을 시:분:초.밀리초 문자열로 포맷팅하는 헬퍼 메서드
    private func formatTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter.string(from: date)
    }
}
