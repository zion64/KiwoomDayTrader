// [TradingLogViewerView.swift - 블럭 1/3]
// ============================================================================
// 파일명: TradingLogViewerView.swift
// 설명: 실시간 시그널·주문 체결 로그 표시, 복원 로그 숨기기 필터 및 맨 좌측 이벤트 발생일시(MM-dd HH:mm:ss.SSS) 통일 뷰어 모듈
// 변경이력:
// 1. 2026-12-25 15:46, 실시간 시그널·주문 체결 로그 표시 및 당일 매매 일지 CSV 내보내기·Finder 열기 구현
// 2. 2026-12-30 07:47, SwiftData 과거 복원 로그를 클릭 한 번으로 숨기고 오늘 실시간 로그만 표시하는 '복원 로그 숨기기' 필터 버튼 UI 추가
// 3. 2026-12-31 11:50, 맨 좌측 타임스탬프를 모든 로그의 실제 이벤트 발생일시(MM-dd HH:mm:ss.SSS KST)로 통일
// 4. 2027-01-02 12:42, Copilot, 로그 심각도와 시그널·매매 이벤트 유형을 별도 배지로 표시
// ============================================================================

import SwiftUI

/// 실시간 시그널 및 매매 이벤트 로그 뷰어 구조체
struct TradingLogViewerView: View {
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var coordinator: AutoTradingCoordinator
    @ObservedObject var nameResolver: StockNameResolver
    let isSimulationMode: Bool
    
    @State private var hideRestoredLogs: Bool = false
    
    private static let kstTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        formatter.dateFormat = "MM-dd HH:mm:ss.SSS"
        return formatter
    }()
    
    /// SwiftData에서 복원된 과거 감사 로그 건수를 계산하는 프로퍼티
    private var restoredLogCount: Int {
        coordinator.logs.reduce(0) { $0 + ($1.isRestoredAuditLog ? 1 : 0) }
    }
    
    /// '복원 로그 숨기기' 필터 상태에 따라 실제 화면에 표시할 로그 목록을 반환하는 프로퍼티
    private var displayedLogs: [TradingLogEntry] {
        guard hideRestoredLogs else { return coordinator.logs }
        return coordinator.logs.filter { !$0.isRestoredAuditLog }
    }
    // [TradingLogViewerView.swift - 블럭 2/3]
    var body: some View {
        let visibleLogs = displayedLogs
        let restoredCount = restoredLogCount
        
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
                
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        hideRestoredLogs.toggle()
                    }
                } label: {
                    Label(
                        hideRestoredLogs ? "복원 로그 숨김 중 (\(restoredCount)건)" : "복원 로그 숨기기 (\(restoredCount)건)",
                        systemImage: hideRestoredLogs ? "eye.slash.fill" : "eye.slash"
                    )
                    .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                }
                .buttonStyle(.bordered)
                .tint(hideRestoredLogs ? .orange : .secondary)
                .disabled(restoredCount == 0 && !hideRestoredLogs)
                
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
                
                Text(hideRestoredLogs ? "표시 \(visibleLogs.count) / 전체 \(coordinator.logs.count)건" : "로그 \(coordinator.logs.count)건")
                    .scaledFont(size: 11, scale: fontScale)
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(Color(nsColor: .controlBackgroundColor))
            
            Divider()
            // [TradingLogViewerView.swift - 블럭 3/3]
            if visibleLogs.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: hideRestoredLogs ? "eye.slash" : "waveform.path.ecg")
                        .scaledFont(size: 28, scale: fontScale)
                        .foregroundColor(.secondary)
                    Text(
                        hideRestoredLogs
                        ? "오늘 발생한 실시간 로그가 아직 없습니다. ('복원 로그 숨김 중' 버튼을 누르면 과거 로그를 볼 수 있습니다)"
                        : "수신된 이벤트 로그가 없습니다. '자동매매 시작'을 눌러 가동하세요."
                    )
                    .scaledFont(size: 13, scale: fontScale)
                    .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                List(visibleLogs) { entry in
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
            
            Text(entry.diagnosticLevel.rawValue)
                .scaledFont(size: 10, weight: .bold, design: .monospaced, scale: fontScale)
                .foregroundColor(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(diagnosticLevelColor(entry.diagnosticLevel)))

            if entry.level == .signal || entry.level == .trade {
                Text(entry.level.rawValue)
                    .scaledFont(size: 10, weight: .bold, design: .monospaced, scale: fontScale)
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(logLevelColor(entry.level)))
            }
            
            if let symbol = entry.symbol {
                Text("[\(nameResolver.formattedTitle(for: symbol))]")
                    .scaledFont(size: 11, weight: .bold, design: .monospaced, scale: fontScale)
            }
            
            Text(entry.message)
                .scaledFont(size: 13, scale: fontScale)
                .foregroundColor(entry.isRestoredAuditLog ? .secondary : .primary)
                .lineLimit(2)
            
            Spacer()
        }
        .padding(.vertical, 2)
    }
    
    private func diagnosticLevelColor(_ level: DiagnosticLogLevel) -> Color {
        switch level {
        case .trace, .debug: return .gray
        case .info: return .blue
        case .warning: return .orange
        case .error, .critical: return .red
        }
    }

    private func logLevelColor(_ level: TradingLogEntry.Level) -> Color {
        switch level {
        case .info: return .blue
        case .signal: return .purple
        case .trade: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }
    
    /// 로그 이벤트 발생일시를 MM-dd HH:mm:ss.SSS (KST) 문자열로 포맷팅하는 헬퍼 메서드
    private func formatTimestamp(_ date: Date) -> String {
        return Self.kstTimestampFormatter.string(from: date)
    }
}
