// ============================================================================
// 파일명: WatchlistSearchSectionView.swift
// 생성일시: 2026-12-26 01:12:00
// 설명: 종목 검색 결과 및 감시 바스켓에 코스피·코스닥 시가총액 순위, NXT 지원/미지원 배지 및 위험종목 경고를 표시하는 뷰 모듈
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
            
            VStack(spacing: 6) {
                ForEach(viewModel.watchlist, id: \.self) { symbol in
                    let meta = nameResolver.metadata(for: symbol)
                    let isNXTMode = SystemSettingsStore.current.exchangeOption == .nxt
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(nameResolver.displayName(for: symbol))
                                    .scaledFont(size: 13, weight: .semibold, scale: fontScale)
                                if let m = meta, m.marketCapRank > 0 {
                                    Text("\(m.marketType) \(m.marketCapRank)위")
                                        .scaledFont(size: 10, design: .monospaced, scale: fontScale)
                                        .foregroundColor(.secondary)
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
                    .padding(.vertical, 5)
                    .padding(.horizontal, 10)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
                }
            }
        }
    }
}
