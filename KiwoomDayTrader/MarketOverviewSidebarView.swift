// ============================================================================
// 파일명: MarketOverviewSidebarView.swift
// 생성일시: 2026-12-26 02:38:00
// 설명: 하단 [종합시황정보] 탭 선택 시 코스피·코스닥·코스피200·나스닥 선물·나스닥·필라델피아 반도체 6대 핵심 지수를 표시하는 뷰 모듈
// ============================================================================

import SwiftUI

/// [종합시황정보] 탭 메인 뷰 구조체 (국내·미국 6대 핵심 지수 실시간 현황판)
struct MarketOverviewSidebarView: View {
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var container: AppDependencyContainer
    @StateObject private var indexService = MarketOverviewIndexService()
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "globe.asia.australia.fill")
                    .scaledFont(size: 15, weight: .bold, scale: fontScale)
                    .foregroundColor(.accentColor)
                Text("종합시황정보 — 국내 · 미국 · 반도체 6대 핵심 지수")
                    .scaledFont(size: 14, weight: .bold, scale: fontScale)
                
                Spacer()
                
                if let updated = indexService.lastUpdated {
                    Text("업데이트: \(formatTime(updated)) (30초 자동갱신)")
                        .scaledFont(size: 11, design: .monospaced, scale: fontScale)
                        .foregroundColor(.secondary)
                } else {
                    Text("지수 데이터 조회 중...")
                        .scaledFont(size: 11, scale: fontScale)
                        .foregroundColor(.secondary)
                }
                
                Button {
                    Task {
                        await indexService.refreshAllIndices()
                    }
                } label: {
                    HStack(spacing: 4) {
                        if indexService.isLoading {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .scaledFont(size: 11, scale: fontScale)
                        }
                        Text("새로고침")
                            .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(indexService.isLoading)
            }
            
            Divider()
            
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("국내 증시 지수 (KRX)")
                        .scaledFont(size: 12, weight: .bold, scale: fontScale)
                        .foregroundColor(.secondary)
                    
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260 * fontScale), spacing: 12)], spacing: 12) {
                        ForEach(indexService.indices.prefix(3)) { item in
                            indexCardView(item: item)
                        }
                    }
                    
                    Divider()
                    
                    Text("미국 · 필라델피아 반도체 지수 (US)")
                        .scaledFont(size: 12, weight: .bold, scale: fontScale)
                        .foregroundColor(.secondary)
                    
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260 * fontScale), spacing: 12)], spacing: 12) {
                        ForEach(indexService.indices.dropFirst(3)) { item in
                            indexCardView(item: item)
                        }
                    }
                }
            }
        }
        .padding(16)
        .onAppear {
            indexService.bindCredentialsProvider { [weak container] in
                container?.currentCredentials ?? .empty
            }
            indexService.startAutoRefresh()
        }
        .onDisappear {
            indexService.stopAutoRefresh()
        }
    }
    
    /// 개별 지수 카드 뷰 헬퍼 메서드
    private func indexCardView(item: MarketIndexQuote) -> some View {
        let isUp = item.change > 0
        let isDown = item.change < 0
        let accentColor: Color = isUp ? .red : (isDown ? .blue : .secondary)
        let arrowSymbol = isUp ? "▲" : (isDown ? "▼" : "-")
        
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.name)
                    .scaledFont(size: 13, weight: .bold, scale: fontScale)
                    .lineLimit(1)
                Spacer()
                Text(item.regionLabel)
                    .scaledFont(size: 10, weight: .semibold, scale: fontScale)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.14)))
                    .foregroundColor(.secondary)
            }
            
            HStack(alignment: .firstTextBaseline) {
                if item.price > 0 {
                    Text(item.formattedPrice)
                        .scaledFont(size: 16, weight: .bold, design: .monospaced, scale: fontScale)
                        .foregroundColor(accentColor)
                    
                    Spacer()
                    
                    Text("\(arrowSymbol) \(item.formattedChange)")
                        .scaledFont(size: 12, weight: .semibold, design: .monospaced, scale: fontScale)
                        .foregroundColor(accentColor)
                        .lineLimit(1)
                } else {
                    Text("조회 대기중")
                        .scaledFont(size: 12, scale: fontScale)
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(accentColor.opacity(item.price > 0 ? 0.30 : 0.14), lineWidth: 1)
        )
    }
    
    private func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        return formatter.string(from: date)
    }
}

