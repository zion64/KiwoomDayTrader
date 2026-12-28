// [블럭 1/1]
// ============================================================================
// 파일명: WatchlistSearchSectionView.swift
// 설명: 현재 선택된 활성 바스켓의 소속 종목 목록(정확히 5개 높이 제한 후 세로 스크롤, 시총 순위·NXT 배지·개별 삭제)을 표시하는 모듈
// 변경이력:
// 1. 2026-12-26 01:12, 종목 검색 결과 및 감시 바스켓에 코스피·코스닥 시가총액 순위, NXT 지원/미지원 배지 및 위험종목 경고 표시 구현
// 2. 2026-12-27 16:18, 감시 종목 바스켓 목록을 최대 5개 높이로 제한하고 5개 초과 시 내부 세로 스크롤 지원 추가
// 3. 2026-12-27 16:38, 각 행의 높이를 42pt로 고정해 6번째 항목이 걸쳐 보이지 않고 정확히 5개까지만 노출되도록 높이 정밀 조정
// 4. 2026-12-28 23:26, 섹션 제목을 고정 라벨('감시 종목 바스켓') 대신 현재 선택된 활성 바스켓 이름으로 동적 표시하도록 개선
// 5. 2026-12-29 00:32, 중복 바스켓 제목 라벨·폴더 버튼·인라인 검색창을 제거하고 종목 추가는 '바스켓 변경' 팝업 창에서 처리하도록 간소화
// ============================================================================

import SwiftUI

/// 현재 활성 바스켓의 소속 종목 목록을 5행 높이로 표시하는 뷰 구조체
struct WatchlistSearchSectionView: View {
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var viewModel: TradingDashboardViewModel
    @ObservedObject var nameResolver: StockNameResolver
    
    var body: some View {
        let maxVisibleItems = 5
        let fixedRowHeight: CGFloat = 42 * fontScale
        let rowSpacing: CGFloat = 6
        let exactViewportHeight: CGFloat = (fixedRowHeight * CGFloat(maxVisibleItems)) + (rowSpacing * CGFloat(maxVisibleItems - 1))
        
        if viewModel.watchlist.isEmpty {
            HStack {
                Text("등록된 종목이 없습니다. [바스켓 변경]에서 종목을 추가하세요.")
                    .scaledFont(size: 11, scale: fontScale)
                    .foregroundColor(.secondary)
                Spacer()
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
        } else if viewModel.watchlist.count > maxVisibleItems {
            ScrollView(.vertical, showsIndicators: true) {
                watchlistRowsStack(rowHeight: fixedRowHeight, spacing: rowSpacing)
                    .padding(.trailing, 4)
            }
            .frame(height: exactViewportHeight)
        } else {
            watchlistRowsStack(rowHeight: fixedRowHeight, spacing: rowSpacing)
        }
    }
    
    private func watchlistRowsStack(rowHeight: CGFloat, spacing: CGFloat) -> some View {
        let isNXTMode = SystemSettingsStore.current.exchangeOption == .nxt
        
        return LazyVStack(spacing: spacing) {
            ForEach(viewModel.watchlist, id: \.self) { symbol in
                let meta = nameResolver.metadata(for: symbol)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(nameResolver.displayName(for: symbol))
                                .scaledFont(size: 13, weight: .semibold, scale: fontScale)
                                .lineLimit(1)
                            if let m = meta, m.marketCapRank > 0 {
                                Text("\(m.marketType) \(m.marketCapRank)위")
                                    .scaledFont(size: 10, design: .monospaced, scale: fontScale)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            if let m = meta, !m.nxtEnable.isEmpty {
                                if m.nxtEnable.uppercased() == "Y" {
                                    Text("NXT")
                                        .scaledFont(size: 9, weight: .bold, scale: fontScale)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(RoundedRectangle(cornerRadius: 3).fill(Color.blue.opacity(0.15)))
                                        .foregroundColor(.blue)
                                } else if isNXTMode {
                                    Text("NXT미지원")
                                        .scaledFont(size: 9, weight: .bold, scale: fontScale)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(RoundedRectangle(cornerRadius: 3).fill(Color.orange.opacity(0.18)))
                                        .foregroundColor(.orange)
                                }
                            }
                        }
                        HStack(spacing: 6) {
                            Text(symbol)
                                .scaledFont(size: 11, design: .monospaced, scale: fontScale)
                                .foregroundColor(.secondary)
                            if let m = meta, m.marketCap > 0 {
                                Text("시총 \(m.formattedMarketCap)")
                                    .scaledFont(size: 10, design: .monospaced, scale: fontScale)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    Spacer()
                    Button {
                        viewModel.removeSymbolFromWatchlist(symbol)
                    } label: {
                        Image(systemName: "trash")
                            .scaledFont(size: 12, scale: fontScale)
                            .foregroundColor(.red)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .frame(height: rowHeight)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
            }
        }
    }
}
