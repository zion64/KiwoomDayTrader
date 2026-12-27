// [블럭 1/2]
// ============================================================================
// 파일명: WatchlistSearchSectionView.swift
// 설명: 종목 검색 결과 및 감시 바스켓(정확히 5개 높이 제한 후 세로 스크롤)에 시가총액 순위·NXT 배지·위험경고를 표시하는 모듈
// 변경이력:
// 1. 2026-12-26 01:12, 종목 검색 결과 및 감시 바스켓에 코스피·코스닥 시가총액 순위, NXT 지원/미지원 배지 및 위험종목 경고 표시 구현
// 2. 2026-12-27 16:18, 감시 종목 바스켓 목록을 최대 5개 높이로 제한하고 5개 초과 시 내부 세로 스크롤 지원 추가
// 3. 2026-12-27 16:38, 각 행의 높이를 42pt로 고정해 6번째 항목이 걸쳐 보이지 않고 정확히 5개까지만 노출되도록 높이 정밀 조정
// ============================================================================

import SwiftUI

/// 감시 바스켓 종목 검색 및 관리 섹션 뷰 구조체
struct WatchlistSearchSectionView: View {
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var viewModel: TradingDashboardViewModel
    @ObservedObject var nameResolver: StockNameResolver
    
    var body: some View {
        let candidates = Array(
            nameResolver.searchStocks(
                query: viewModel.searchQuery,
                excluding: Set(viewModel.watchlist)
            ).prefix(8)
        )
        
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                Text("감시 종목 바스켓")
                    .scaledFont(size: 13, weight: .bold, scale: fontScale)
                    .lineLimit(1)
                
                Text("(\(viewModel.watchlist.count))")
                    .scaledFont(size: 11.5, weight: .bold, design: .monospaced, scale: fontScale)
                    .foregroundColor(.accentColor)
                    .fixedSize()
                
                Spacer(minLength: 4)
                
                Text("\(nameResolver.symbolToItemMap.count)종")
                    .scaledFont(size: 10, weight: .medium, design: .monospaced, scale: fontScale)
                    .foregroundColor(.secondary)
                    .fixedSize()
                
                Button {
                    Task {
                        await nameResolver.syncFullMarketCatalog(force: true)
                    }
                } label: {
                    HStack(spacing: 3) {
                        if nameResolver.isSyncingCatalog {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .scaledFont(size: 10, scale: fontScale)
                        }
                        Text(nameResolver.isSyncingCatalog ? "갱신중" : "DB 갱신")
                            .scaledFont(size: 10, weight: .semibold, scale: fontScale)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(nameResolver.isSyncingCatalog)
                .fixedSize()
                .help(
                    nameResolver.lastMasterSyncDate.map { "전 종목 마스터 강제 재동기화 (최종: \($0))" }
                        ?? "전 종목 마스터 서버에서 강제 재동기화"
                )
                
                Button {
                    nameResolver.revealDatabaseInFinder()
                } label: {
                    Image(systemName: "folder")
                        .scaledFont(size: 10, scale: fontScale)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .help("전 종목 로컬 DB 파일(stock_master_db.json) Finder에서 보기")
            }
            
            HStack(spacing: 6) {
                TextField("종목명 또는 코드 검색 (예: 한미반도체)", text: $viewModel.searchQuery)
                    .scaledFont(size: 12, scale: fontScale)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        viewModel.submitSearchQuery()
                    }
                
                Button("추가") {
                    viewModel.submitSearchQuery()
                }
                .scaledFont(size: 12, weight: .medium, scale: fontScale)
                .buttonStyle(.bordered)
                .disabled(viewModel.searchQuery.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            
            if !candidates.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(candidates) { item in
                        Button {
                            viewModel.selectSearchItem(item)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text(item.name)
                                        .scaledFont(size: 12, weight: .semibold, scale: fontScale)
                                    Text("(\(item.symbol))")
                                        .scaledFont(size: 10, design: .monospaced, scale: fontScale)
                                        .foregroundColor(.secondary)
                                    
                                    if item.nxtEnable == "Y" {
                                        Text("NXT")
                                            .scaledFont(size: 9, weight: .bold, scale: fontScale)
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(RoundedRectangle(cornerRadius: 3).fill(Color.blue.opacity(0.15)))
                                            .foregroundColor(.blue)
                                    }
                                    
                                    if item.isRiskyStock {
                                        Text(item.state.isEmpty ? "주의" : item.state)
                                            .scaledFont(size: 9, weight: .bold, scale: fontScale)
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(RoundedRectangle(cornerRadius: 3).fill(Color.red.opacity(0.15)))
                                            .foregroundColor(.red)
                                    }
                                    
                                    Spacer()
                                    
                                    Image(systemName: "plus.circle.fill")
                                        .scaledFont(size: 12, scale: fontScale)
                                        .foregroundColor(.accentColor)
                                }
                                HStack(spacing: 6) {
                                    if item.marketCapRank > 0 {
                                        Text("\(item.marketType) \(item.marketCapRank)위 · 시총 \(item.formattedMarketCap)")
                                            .scaledFont(size: 10, design: .monospaced, scale: fontScale)
                                            .foregroundColor(.secondary)
                                    } else {
                                        Text(item.marketType)
                                            .scaledFont(size: 10, scale: fontScale)
                                            .foregroundColor(.secondary)
                                    }
                                    
                                    if !item.upName.isEmpty {
                                        Text("· \(item.upName)")
                                            .scaledFont(size: 10, scale: fontScale)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .padding(.vertical, 5)
                            .padding(.horizontal, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: .controlBackgroundColor)))
                    }
                }
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
            }
            
            watchlistItemsContainer
        }
    }
    // [블럭 2/2]
        /// 감시 종목 바스켓 목록 컨테이너 (정확히 5개 행 높이만 노출하고 5개 초과 시 세로 스크롤 제공)
        @ViewBuilder
        private var watchlistItemsContainer: some View {
            let maxVisibleItems = 5
            let fixedRowHeight: CGFloat = 42 * fontScale
            let rowSpacing: CGFloat = 6
            let exactViewportHeight: CGFloat = (fixedRowHeight * CGFloat(maxVisibleItems)) + (rowSpacing * CGFloat(maxVisibleItems - 1))
            
            if viewModel.watchlist.count > maxVisibleItems {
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
