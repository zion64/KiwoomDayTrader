// ============================================================================
// 파일명: MarketOverviewSidebarView.swift
// 생성일시: 2026-12-26 15:46:00
// 설명: 상단 코스피·코스닥 실시간 시장 국면 배지 바 및 국내·미국 6대 핵심 지수 현황판 뷰 모듈
// ============================================================================

import SwiftUI

/// [종합시황정보] 탭 메인 뷰 구조체 (코스피·코스닥 국면 배지 + 국내·미국 6대 핵심 지수 실시간 현황판)
struct MarketOverviewSidebarView: View {
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var container: AppDependencyContainer
    @ObservedObject var indexService: MarketOverviewIndexService
    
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
            
            marketRegimeBannerBar
            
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
    }
    
    /// 코스피·코스닥 5단계 시장 국면 요약 배지 바
    private var marketRegimeBannerBar: some View {
        let avgSentiment = averageBasketSentimentScore()
        let kospi = indexService.evaluateMarketRegime(marketId: "KOSPI", basketAverageSentiment: avgSentiment)
        let kosdaq = indexService.evaluateMarketRegime(marketId: "KOSDAQ", basketAverageSentiment: avgSentiment)
        
        return HStack(spacing: 12) {
            regimeDetailBadge(title: "코스피 흐름", result: kospi)
            regimeDetailBadge(title: "코스닥 흐름", result: kosdaq)
            
            Spacer()
            
            if let score = avgSentiment {
                Text("바스켓 평균 매매심리: \(score)점")
                    .scaledFont(size: 11, weight: .semibold, design: .monospaced, scale: fontScale)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
        )
    }
    
    private func regimeDetailBadge(
        title: String,
        result: (phase: MarketRegimePhase, changePercent: Double, isReady: Bool)
    ) -> some View {
        let color = result.isReady ? result.phase.badgeColor : .secondary
        return HStack(spacing: 6) {
            Text(title)
                .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                .foregroundColor(.secondary)
            
            if result.isReady {
                Label(
                    String(format: "%@ (%+.2f%%)", result.phase.rawValue, result.changePercent),
                    systemImage: result.phase.symbolIcon
                )
                .scaledFont(size: 11, weight: .bold, design: .monospaced, scale: fontScale)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(color.opacity(0.16)))
                .foregroundColor(color)
            } else {
                Text("데이터 수신 대기")
                    .scaledFont(size: 11, scale: fontScale)
                    .foregroundColor(.secondary)
            }
        }
    }
    
    private func averageBasketSentimentScore() -> Int? {
        let scores = container.coordinator.liveMetricsMap.values.map { $0.sentimentScore }
        guard !scores.isEmpty else { return nil }
        return scores.reduce(0, +) / scores.count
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
                
                if (item.id == "KOSPI" || item.id == "KOSDAQ"), item.price > 0 {
                    let regime = indexService.evaluateMarketRegime(
                        marketId: item.id,
                        basketAverageSentiment: averageBasketSentimentScore()
                    )
                    Text(regime.phase.rawValue)
                        .scaledFont(size: 10, weight: .bold, scale: fontScale)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(regime.phase.badgeColor.opacity(0.16)))
                        .foregroundColor(regime.phase.badgeColor)
                } else {
                    Text(item.regionLabel)
                        .scaledFont(size: 10, weight: .semibold, scale: fontScale)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.14)))
                        .foregroundColor(.secondary)
                }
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
