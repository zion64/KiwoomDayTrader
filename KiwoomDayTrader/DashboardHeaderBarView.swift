// ============================================================================
// 파일명: DashboardHeaderBarView.swift
// 생성일시: 2026-12-25 22:32:00
// 설명: 단축키 연동 글꼴 배율 표시(100% 한 줄 고정) 및 글자 잘림 없는 상단 매매·설정 제어 헤더 모듈
// ============================================================================

import SwiftUI

/// 대시보드 최상단 상태 표시 및 전역 제어 헤더 뷰 구조체
struct DashboardHeaderBarView: View {
    @Environment(\.appFontScale) private var fontScale
    @AppStorage("appFontScale") private var storedFontScale: Double = 1.0
    @ObservedObject var container: AppDependencyContainer
    @ObservedObject var viewModel: TradingDashboardViewModel
    @ObservedObject var coordinator: AutoTradingCoordinator
    @ObservedObject var scheduler: MarketScheduler
    @Binding var showApiSettingsSheet: Bool
    @Binding var showSystemSettingsSheet: Bool
    
    var body: some View {
        HStack(spacing: 10) {
            statusBadgeGroup
            Spacer(minLength: 8)
            fontScaleControlGroup
            Divider().frame(height: 20)
            simulationToggleButton
            actionButtonGroup
            Divider().frame(height: 20)
            
            Button {
                showApiSettingsSheet = true
            } label: {
                Label("API 설정", systemImage: "key.fill")
                    .scaledFont(size: 11, weight: .medium, scale: fontScale)
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .fixedSize()
            
            Button {
                showSystemSettingsSheet = true
            } label: {
                Label("시스템 설정", systemImage: "slider.horizontal.3")
                    .scaledFont(size: 11, weight: .medium, scale: fontScale)
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor))
    }
    
    private var statusBadgeGroup: some View {
        let exchange = SystemSettingsStore.current.exchangeOption
        return HStack(spacing: 7) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 9, height: 9)
            
            Text("시장: \(scheduler.currentStatus.rawValue)")
                .scaledFont(size: 12, weight: .semibold, scale: fontScale)
                .lineLimit(1)
                .fixedSize()
            
            if let holiday = scheduler.holidayReason {
                Text("(\(holiday))")
                    .scaledFont(size: 11, weight: .bold, scale: fontScale)
                    .foregroundColor(.orange)
                    .lineLimit(1)
                    .fixedSize()
            }
            
            Text("[\(exchange.rawValue)]")
                .scaledFont(size: 10, weight: .bold, design: .monospaced, scale: fontScale)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(0.16)))
                .foregroundColor(.accentColor)
                .fixedSize()
            
            Text("시세:\(coordinator.isStreaming ? "수신중" : "중지")")
                .scaledFont(size: 11, weight: .medium, scale: fontScale)
                .foregroundColor(coordinator.isStreaming ? .blue : .secondary)
                .lineLimit(1)
                .fixedSize()
            
            Text("매매:\(coordinator.isAutoTradingEnabled ? "가동중" : "대기")")
                .scaledFont(size: 11, weight: .medium, scale: fontScale)
                .foregroundColor(coordinator.isAutoTradingEnabled ? .green : .secondary)
                .lineLimit(1)
                .fixedSize()
            
            if container.isSimulationMode {
                Text("[시뮬레이션]")
                    .scaledFont(size: 10, weight: .bold, scale: fontScale)
                    .foregroundColor(.purple)
                    .fixedSize()
            } else if container.currentCredentials.isValid {
                Text(container.currentCredentials.isMockTrading ? "[모의투자]" : "[실전투자]")
                    .scaledFont(size: 10, weight: .bold, scale: fontScale)
                    .foregroundColor(container.currentCredentials.isMockTrading ? .blue : .red)
                    .fixedSize()
            } else {
                Text("[API 미설정]")
                    .scaledFont(size: 10, weight: .bold, scale: fontScale)
                    .foregroundColor(.orange)
                    .fixedSize()
            }
        }
    }
    
    private var fontScaleControlGroup: some View {
        HStack(spacing: 4) {
            Button {
                storedFontScale = max(0.85, (storedFontScale - 0.1).roundedToTenth())
            } label: {
                Image(systemName: "textformat.size.smaller")
                    .scaledFont(size: 11, scale: fontScale)
            }
            .buttonStyle(.bordered)
            .help("글자 작게 (⌘-)")
            
            Text("\(Int((storedFontScale * 100).rounded()))%")
                .scaledFont(size: 11, weight: .semibold, design: .monospaced, scale: fontScale)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 42)
            
            Button {
                storedFontScale = min(1.50, (storedFontScale + 0.1).roundedToTenth())
            } label: {
                Image(systemName: "textformat.size.larger")
                    .scaledFont(size: 11, scale: fontScale)
            }
            .buttonStyle(.bordered)
            .help("글자 크게 (⌘+)")
        }
        .fixedSize()
    }
    
    private var simulationToggleButton: some View {
        Button {
            let nextState = !container.isSimulationMode
            Task {
                await container.toggleSimulationMode(nextState)
                if nextState || container.currentCredentials.isValid {
                    await container.coordinator.startMarketStreaming(watchlist: viewModel.watchlist)
                }
            }
        } label: {
            Label(
                container.isSimulationMode ? "시뮬 종료" : "가상 시뮬",
                systemImage: container.isSimulationMode ? "stop.circle" : "play.laptopcomputer"
            )
            .scaledFont(size: 11, weight: .semibold, scale: fontScale)
            .lineLimit(1)
        }
        .buttonStyle(.bordered)
        .tint(container.isSimulationMode ? .purple : .secondary)
        .fixedSize()
    }
    
    private var actionButtonGroup: some View {
        HStack(spacing: 6) {
            Button {
                viewModel.toggleMarketStreaming()
            } label: {
                Label(
                    coordinator.isStreaming ? "시세수신 종료" : "시세수신 시작",
                    systemImage: coordinator.isStreaming ? "antenna.radiowaves.left.and.right.slash" : "antenna.radiowaves.left.and.right"
                )
                .scaledFont(size: 11, weight: .medium, scale: fontScale)
                .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .tint(coordinator.isStreaming ? .blue : .secondary)
            .disabled(!container.currentCredentials.isValid && !container.isSimulationMode)
            .fixedSize()
            
            Button {
                viewModel.toggleAutoTrading()
            } label: {
                Label(
                    coordinator.isAutoTradingEnabled ? "자동매매 종료" : "자동매매 시작",
                    systemImage: coordinator.isAutoTradingEnabled ? "stop.fill" : "play.fill"
                )
                .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                .lineLimit(1)
            }
            .buttonStyle(.borderedProminent)
            .tint(coordinator.isAutoTradingEnabled ? .red : .green)
            .disabled(!container.currentCredentials.isValid && !container.isSimulationMode)
            .fixedSize()
            
            Button {
                viewModel.showLiquidateConfirm = true
            } label: {
                Label("전량 청산", systemImage: "bolt.slash.fill")
                    .scaledFont(size: 11, weight: .medium, scale: fontScale)
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .tint(.orange)
            .disabled(!container.currentCredentials.isValid && !container.isSimulationMode)
            .fixedSize()
            
            Button {
                viewModel.triggerEmergencyStop()
            } label: {
                Label("KILL SWITCH", systemImage: "exclamationmark.octagon.fill")
                    .scaledFont(size: 11, weight: .bold, scale: fontScale)
                    .lineLimit(1)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .fixedSize()
        }
    }
    
    private var statusDotColor: Color {
        switch scheduler.currentStatus {
        case .activeTrading: return .green
        case .holidayClosed: return .orange
        default: return .gray
        }
    }
}

private extension Double {
    func roundedToTenth() -> Double {
        return (self * 10).rounded() / 10
    }
}
