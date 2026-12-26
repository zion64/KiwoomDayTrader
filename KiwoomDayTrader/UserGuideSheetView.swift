// ============================================================================
// 파일명: UserGuideSheetView.swift
// 설명: Apple Developer Documentation(DocC) 스타일의 트리 목차·실시간 검색·히스토리 네비게이션·히어로 배너·시각적 다이어그램 사용자 가이드 뷰 모듈
// 변경이력:
// 1. 2026-12-26 00:42, 7개 챕터 비즈니스 사용자 가이드 초기 구현
// 2. 2026-12-27 00:10, NXT 프리마켓, 10호가 수동매매, 2단 시황 바, 급락장 방어, 위험·스팩 차단, 정량 성과 리포트 및 API URL 로깅 반영
// 3. 2026-12-27 00:15, Xcode Developer Documentation 스타일(접이식 트리 목차, 하단 Filter, < > 히스토리 버튼, 실시간 검색창, 히어로 배너, Overview 및 다이어그램 카드)로 전면 개편
// 4. 2026-12-27 00:22, DocTopicPage의 Hashable/Equatable 준수를 위해 튜플 배열을 DocFlowStep 구조체로 교체
// ============================================================================

import SwiftUI

/// 문서 내 플로우 다이어그램 단계 모델
private struct DocFlowStep: Identifiable, Hashable {
    var id: String { "\(accent)-\(title)" }
    let title: String
    let detail: String
    let accent: String
    
    init(_ title: String, _ detail: String, _ accent: String) {
        self.title = title
        self.detail = detail
        self.accent = accent
    }
}

/// 문서 내 개별 토픽 섹션 모델
private struct DocSectionBlock: Identifiable, Hashable {
    let id: String
    let title: String
    let bullets: [String]
    let highlightBadges: [String]
}

/// Xcode Developer Documentation 스타일 문서 페이지 모델
private struct DocTopicPage: Identifiable, Hashable {
    let id: String
    let category: String
    let title: String
    let symbolName: String
    let heroSummary: String
    let overview: String
    let diagramSteps: [DocFlowStep]
    let sections: [DocSectionBlock]
}

/// Xcode Developer Documentation 스타일 사용자 가이드 뷰 구조체
struct UserGuideSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appFontScale) private var fontScale
    
    @State private var selectedPageID: String = "overview-start"
    @State private var historyStack: [String] = ["overview-start"]
    @State private var historyIndex: Int = 0
    @State private var sidebarFilterText: String = ""
    @State private var topSearchQuery: String = ""
    @State private var expandedCategories: Set<String> = [
        "Essentials · 시작 및 환경",
        "Market & Guards · 거래소·차단 가드",
        "Trading Engine · 전략·수동주문",
        "Risk & Analytics · 자금·성과·로그"
    ]
    
    private let allPages: [DocTopicPage] = Self.buildDocumentationPages()
    
    private var currentPage: DocTopicPage {
        allPages.first(where: { $0.id == selectedPageID }) ?? allPages[0]
    }
    
    private var topSearchResults: [DocTopicPage] {
        let trimmed = topSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return [] }
        return allPages.filter { page in
            page.title.lowercased().contains(trimmed)
            || page.heroSummary.lowercased().contains(trimmed)
            || page.overview.lowercased().contains(trimmed)
            || page.sections.contains { sec in
                sec.title.lowercased().contains(trimmed)
                || sec.bullets.contains { $0.lowercased().contains(trimmed) }
            }
        }
    }
    
    var body: some View {
        NavigationSplitView {
            sidebarTreeView
                .navigationSplitViewColumnWidth(min: 250, ideal: 270, max: 320)
        } detail: {
            VStack(spacing: 0) {
                docTopToolbar
                Divider()
                
                ZStack(alignment: .top) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 22) {
                            docHeroBanner(for: currentPage)
                            docOverviewSection(for: currentPage)
                            
                            if !currentPage.diagramSteps.isEmpty {
                                docArchitectureDiagramCard(steps: currentPage.diagramSteps)
                            }
                            
                            docTopicsListSection(for: currentPage)
                        }
                        .padding(28)
                        .frame(maxWidth: 860, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    
                    if !topSearchResults.isEmpty {
                        searchResultsPopoverOverlay
                    }
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 1060, height: 740)
    }

    /// Xcode 문서 좌측 접이식 트리 목차 + 하단 Filter 입력바
    private var sidebarTreeView: some View {
        let categories = [
            "Essentials · 시작 및 환경",
            "Market & Guards · 거래소·차단 가드",
            "Trading Engine · 전략·수동주문",
            "Risk & Analytics · 자금·성과·로그"
        ]
        let filter = sidebarFilterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "books.vertical.fill")
                    .scaledFont(size: 12, weight: .bold, scale: fontScale)
                    .foregroundColor(.accentColor)
                Text("KiwoomDayTrader 문서")
                    .scaledFont(size: 12, weight: .bold, scale: fontScale)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(nsColor: .controlBackgroundColor))
            
            Divider()
            
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(categories, id: \.self) { category in
                        let pagesInCat = allPages.filter { page in
                            page.category == category && (
                                filter.isEmpty
                                || page.title.lowercased().contains(filter)
                                || page.sections.contains { $0.title.lowercased().contains(filter) }
                            )
                        }
                        if !pagesInCat.isEmpty {
                            let isExpanded = expandedCategories.contains(category) || !filter.isEmpty
                            VStack(alignment: .leading, spacing: 2) {
                                Button {
                                    if expandedCategories.contains(category) {
                                        expandedCategories.remove(category)
                                    } else {
                                        expandedCategories.insert(category)
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                            .scaledFont(size: 9, weight: .bold, scale: fontScale)
                                            .foregroundColor(.secondary)
                                            .frame(width: 10)
                                        Text(category)
                                            .scaledFont(size: 11, weight: .bold, scale: fontScale)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(.vertical, 4)
                                    .padding(.horizontal, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                
                                if isExpanded {
                                    ForEach(pagesInCat) { page in
                                        let isSelected = page.id == selectedPageID
                                        Button {
                                            navigateToPage(id: page.id)
                                        } label: {
                                            HStack(spacing: 7) {
                                                Image(systemName: page.symbolName)
                                                    .scaledFont(size: 11, scale: fontScale)
                                                    .frame(width: 16)
                                                Text(page.title)
                                                    .scaledFont(size: 12, weight: isSelected ? .semibold : .regular, scale: fontScale)
                                                    .lineLimit(1)
                                                Spacer()
                                            }
                                            .padding(.leading, 18)
                                            .padding(.trailing, 8)
                                            .padding(.vertical, 6)
                                            .background(
                                                RoundedRectangle(cornerRadius: 6)
                                                    .fill(isSelected ? Color.accentColor : Color.clear)
                                            )
                                            .foregroundColor(isSelected ? .white : .primary)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(.bottom, 4)
                        }
                    }
                }
                .padding(8)
            }
            
            Divider()
            
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .scaledFont(size: 12, scale: fontScale)
                    .foregroundColor(.secondary)
                TextField("Filter", text: $sidebarFilterText)
                    .scaledFont(size: 11, scale: fontScale)
                    .textFieldStyle(.plain)
                if !sidebarFilterText.isEmpty {
                    Button {
                        sidebarFilterText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .scaledFont(size: 11, scale: fontScale)
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color(nsColor: .controlBackgroundColor))
        }
    }

    /// 상단 Xcode 문서 스타일 툴바 (< > 히스토리 · Breadcrumb · Search documentation · 닫기)
    private var docTopToolbar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 2) {
                    Button {
                        goBack()
                    } label: {
                        Image(systemName: "chevron.left")
                            .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                            .frame(width: 24, height: 22)
                    }
                    .buttonStyle(.bordered)
                    .disabled(historyIndex <= 0)
                    
                    Button {
                        goForward()
                    } label: {
                        Image(systemName: "chevron.right")
                            .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                            .frame(width: 24, height: 22)
                    }
                    .buttonStyle(.bordered)
                    .disabled(historyIndex >= historyStack.count - 1)
                }
                
                Spacer()
                
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .scaledFont(size: 11, scale: fontScale)
                        .foregroundColor(.secondary)
                    TextField("Search documentation", text: $topSearchQuery)
                        .scaledFont(size: 12, scale: fontScale)
                        .textFieldStyle(.plain)
                    if !topSearchQuery.isEmpty {
                        Button {
                            topSearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .scaledFont(size: 11, scale: fontScale)
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(width: 310)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .windowBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.28), lineWidth: 1))
                
                Spacer()
                
                Button("닫기") {
                    dismiss()
                }
                .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor))
            
            Divider()
            
            HStack(spacing: 6) {
                Image(systemName: currentPage.symbolName)
                    .scaledFont(size: 10.5, scale: fontScale)
                    .foregroundColor(.accentColor)
                Text("KiwoomDayTrader")
                    .foregroundColor(.secondary)
                Text(">")
                    .foregroundColor(.secondary)
                Text(currentPage.category)
                    .foregroundColor(.secondary)
                Text(">")
                    .foregroundColor(.secondary)
                Text(currentPage.title)
                    .fontWeight(.semibold)
                Spacer()
            }
            .scaledFont(size: 11, scale: fontScale)
            .padding(.horizontal, 18)
            .padding(.vertical, 5)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.7))
        }
    }
    
    private var searchResultsPopoverOverlay: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("검색 결과 (\(topSearchResults.count)건)")
                .scaledFont(size: 10.5, weight: .bold, scale: fontScale)
                .foregroundColor(.secondary)
                .padding(.horizontal, 10)
                .padding(.top, 6)
            
            ForEach(topSearchResults) { item in
                Button {
                    navigateToPage(id: item.id)
                    topSearchQuery = ""
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: item.symbolName)
                            .foregroundColor(.accentColor)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .scaledFont(size: 12, weight: .bold, scale: fontScale)
                            Text(item.heroSummary)
                                .scaledFont(size: 10.5, scale: fontScale)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, 6)
        .frame(width: 440)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.3), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
        .padding(.top, 6)
    }

    /// Xcode 문서 스타일 대형 블루/인디고 그라데이션 히어로 배너
    private func docHeroBanner(for page: DocTopicPage) -> some View {
        ZStack(alignment: .trailing) {
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.25, blue: 0.52),
                    Color(red: 0.12, green: 0.42, blue: 0.78)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            
            Image(systemName: page.symbolName)
                .font(.system(size: 96 * fontScale, weight: .bold))
                .foregroundColor(.white.opacity(0.14))
                .padding(.trailing, 28)
            
            VStack(alignment: .leading, spacing: 8) {
                Text(page.category.uppercased())
                    .scaledFont(size: 10.5, weight: .bold, design: .monospaced, scale: fontScale)
                    .foregroundColor(.white.opacity(0.78))
                
                Text(page.title)
                    .scaledFont(size: 26, weight: .bold, scale: fontScale)
                    .foregroundColor(.white)
                
                Text(page.heroSummary)
                    .scaledFont(size: 13.5, weight: .medium, scale: fontScale)
                    .foregroundColor(.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
    
    /// Xcode 문서 스타일 Overview 섹션
    private func docOverviewSection(for page: DocTopicPage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Overview")
                .scaledFont(size: 20, weight: .bold, scale: fontScale)
            
            Text(page.overview)
                .scaledFont(size: 13, scale: fontScale)
                .foregroundColor(.primary.opacity(0.88))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    
    /// 시각적 플로우 다이어그램 / 핵심 수치 요약 카드
    private func docArchitectureDiagramCard(steps: [DocFlowStep]) -> some View {
        HStack(spacing: 10) {
            ForEach(Array(steps.enumerated()), id: \.element.id) { idx, step in
                VStack(alignment: .leading, spacing: 5) {
                    Text(step.accent)
                        .scaledFont(size: 10, weight: .bold, design: .monospaced, scale: fontScale)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                        .foregroundColor(.accentColor)
                    
                    Text(step.title)
                        .scaledFont(size: 12.5, weight: .bold, scale: fontScale)
                    
                    Text(step.detail)
                        .scaledFont(size: 11, scale: fontScale)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.22), lineWidth: 1))
                
                if idx < steps.count - 1 {
                    Image(systemName: "arrow.right")
                        .scaledFont(size: 12, weight: .bold, scale: fontScale)
                        .foregroundColor(.secondary)
                }
            }
        }
    }
    
    /// Topics 상세 가이드 카드 리스트
    private func docTopicsListSection(for page: DocTopicPage) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Topics")
                .scaledFont(size: 20, weight: .bold, scale: fontScale)
            
            ForEach(page.sections) { section in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text(section.title)
                            .scaledFont(size: 14, weight: .bold, scale: fontScale)
                            .foregroundColor(.accentColor)
                        Spacer()
                        ForEach(section.highlightBadges, id: \.self) { badge in
                            Text(badge)
                                .scaledFont(size: 10, weight: .semibold, design: .monospaced, scale: fontScale)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.secondary.opacity(0.14)))
                                .foregroundColor(.secondary)
                        }
                    }
                    
                    ForEach(section.bullets, id: \.self) { bullet in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .scaledFont(size: 11, scale: fontScale)
                                .foregroundColor(.accentColor.opacity(0.8))
                                .padding(.top, 2)
                            Text(bullet)
                                .scaledFont(size: 12.5, scale: fontScale)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.secondary.opacity(0.2), lineWidth: 1))
            }
        }
    }
    
    private func navigateToPage(id: String) {
        guard id != selectedPageID else { return }
        if historyIndex < historyStack.count - 1 {
            historyStack = Array(historyStack.prefix(historyIndex + 1))
        }
        historyStack.append(id)
        historyIndex = historyStack.count - 1
        selectedPageID = id
    }
    
    private func goBack() {
        guard historyIndex > 0 else { return }
        historyIndex -= 1
        selectedPageID = historyStack[historyIndex]
    }
    
    private func goForward() {
        guard historyIndex < historyStack.count - 1 else { return }
        historyIndex += 1
        selectedPageID = historyStack[historyIndex]
    }

    /// 7개 문서 페이지 데이터 정의 (전반부 4개 페이지)
    private static func buildDocumentationPages() -> [DocTopicPage] {
        return [
            DocTopicPage(
                id: "overview-start",
                category: "Essentials · 시작 및 환경",
                title: "서비스 개요 및 시작하기",
                symbolName: "sparkles",
                heroSummary: "키움 REST API 기반 초단타·데이 트레이딩 엔진, 10호가 수동주문 및 정량 성과 분석을 통합한 macOS 네이티브 트레이딩 터미널입니다.",
                overview: "KiwoomDayTrader는 실시간 체결·호가 미시구조 분석과 엄격한 자금 통제 가드를 결합해 개인 투자자도 기관 트레이딩 데스크 수준의 리스크 관리와 실행 속도를 활용할 수 있도록 설계되었습니다.",
                diagramSteps: [
                    DocFlowStep("1. API 키 설정", "모의·실전 분리 슬롯 및 Keychain 암호화 저장", "API Settings"),
                    DocFlowStep("2. 바스켓 구성", "전 종목 DB(시총순위) 검색 및 위험종목 자동 필터", "Watchlist"),
                    DocFlowStep("3. 실시간 관제", "시세수신 ON 후 10호가·이평각도·매매심리 모니터링", "Live Stream"),
                    DocFlowStep("4. 자동·수동 집행", "알고리즘 자동매매 또는 호가 클릭 수동주문 실행", "Execution")
                ],
                sections: [
                    DocSectionBlock(
                        id: "auth-slot",
                        title: "모의투자 · 실전투자 분리 인증 슬롯 & Keychain 보안",
                        bullets: [
                            "상단 [API 설정]에서 모의투자(mockapi)와 실전투자(api)를 전환하면 각 환경의 App Key · App Secret · 계좌번호(8자리)가 독립 슬롯으로 분리 보관됩니다.",
                            "활성 인증키는 macOS Keychain에 암호화 저장되며, 상단 헤더의 [모의투자 / 실전투자 / 시뮬레이션] 배지로 현재 운용 모드를 한눈에 구분할 수 있습니다."
                        ],
                        highlightBadges: ["Keychain", "모의/실전 분리"]
                    ),
                    DocSectionBlock(
                        id: "sim-mode",
                        title: "가상 시뮬레이션 모드 (기본 5,000만원 · 20% 한도 자동 연동)",
                        bullets: [
                            "주말·공휴일 휴장일에도 상단 [시뮬레이션 모드] 스위치를 켜면 주문가능 예수금 50,000,000원과 종목당 투입한도액 10,000,000원(20%)이 자동 세팅됩니다.",
                            "시뮬레이션 실행 중 [가상예수금] 금액을 변경하고 [세팅] 버튼을 누르면 실시간 시세수신이나 자동매매 중단 없이 주문가능 예수금과 20% 한도액만 즉시 갱신됩니다."
                        ],
                        highlightBadges: ["50,000,000원", "20% 한도 연동"]
                    ),
                    DocSectionBlock(
                        id: "backup-restore",
                        title: "전체 환경 백업 및 원클릭 복원 (POSIX 0600 보안 권한)",
                        bullets: [
                            "[시스템 설정] 하단의 [전체 백업 내보내기]를 누르면 API 키, 감시 바스켓, 거래소·수수료·로깅 설정, 전략 프리셋이 소유자 전용(0600) 권한의 JSON 파일로 저장됩니다."
                        ],
                        highlightBadges: ["JSON 백업", "0600 권한"]
                    )
                ]
            ),
            DocTopicPage(
                id: "exchange-nxt",
                category: "Market & Guards · 거래소·차단 가드",
                title: "거래소(KRX·NXT·SOR) 및 NXT 프리마켓",
                symbolName: "building.columns",
                heroSummary: "한국거래소(KRX), 대체거래소 넥스트레이드(NXT) 및 스마트 최선집행(SOR)과 08:00~08:50 NXT 프리마켓 자동매매를 지원합니다.",
                overview: "시장 운영 시간과 거래소 환경에 맞춰 주문 거래소 코드(dmst_stex_tp)와 종목코드 접미사(_NX)를 자동 변환하며, 프리마켓 규정 위반이나 미지원 종목 주문을 사전에 차단합니다.",
                diagramSteps: [
                    DocFlowStep("08:00 ~ 08:48", "NXT 프리마켓 지정가(trde_tp: 0) 자동매매 가동", "NXT Pre-Market"),
                    DocFlowStep("08:48 ~ 08:50", "프리마켓 종료 전 보유 물량 자동 일괄 청산(옵션)", "Pre-Liquidate"),
                    DocFlowStep("09:00 ~ 15:15", "KRX / NXT / SOR 정규장 자동매매 실행", "Regular Session"),
                    DocFlowStep("15:15 ~ 15:30", "장 마감 전 오버나잇 갭 리스크 차단 전량 청산", "Closing Guard")
                ],
                sections: [
                    DocSectionBlock(
                        id: "exchange-modes",
                        title: "KRX · NXT · SOR 거래소 구분 및 프리마켓 규정 준수",
                        bullets: [
                            "KRX: 한국거래소 단일 시장 기준으로 시세·계좌·주문을 처리합니다.",
                            "NXT: 대체거래소 전용 시장(_NX 시세 및 NXT 주문)으로 동작하며, [시스템 설정]에서 NXT 프리마켓 허용 시 08:00~08:50 구간에는 시장가 대신 지정가(trde_tp: 0)로 자동 주문합니다.",
                            "NXT 미지원 종목 사전 차단: NXT 모드 또는 프리마켓 구간에서는 로컬 DB의 nxtEnable == 'Y' 여부를 검증해 미지원 종목 매수를 원천 차단합니다."
                        ],
                        highlightBadges: ["KRX", "NXT 08:00~08:50", "SOR"]
                    )
                ]
            ),
            DocTopicPage(
                id: "restricted-guard",
                category: "Market & Guards · 거래소·차단 가드",
                title: "전 종목 DB 및 위험·스팩(SPAC) 자동 차단",
                symbolName: "exclamationmark.shield.fill",
                heroSummary: "코스피·코스닥 상장 전 종목의 시가총액 순위를 계산하고 관리·투자위험·스팩 종목의 자동 진입을 원천 봉쇄합니다.",
                overview: "키움 서버(ka10099)에서 수신한 전 종목 마스터 데이터를 로컬 DB(stock_master_db.json)에 저장하여 시가총액 및 시장 내 순위를 산출하며, 부실·투기성 종목의 신규 매수를 자동 차단합니다.",
                diagramSteps: [],
                sections: [
                    DocSectionBlock(
                        id: "db-sync",
                        title: "전 종목 로컬 DB 동기화 및 시가총액 순위 산출",
                        bullets: [
                            "코스피·코스닥 전 종목(4,300여 종)의 전일종가, 상장주식수, 관리/투자유의 상태, NXT 거래 가능 여부를 로컬 DB에 저장합니다.",
                            "시뮬레이션 모드 중에도 유효한 API 키가 등록되어 있으면 [DB 갱신] 버튼을 눌러 최신 종목 마스터를 서버에서 동기화할 수 있습니다."
                        ],
                        highlightBadges: ["ka10099", "시총 순위"]
                    ),
                    DocSectionBlock(
                        id: "block-list",
                        title: "자동매매 신규 진입 원천 차단 대상 (Restricted List)",
                        bullets: [
                            "관리종목 · 거래정지 · 투자주의/경고/위험 · 투자주의환기 · 불성실공시법인 · 정리매매 및 스팩(SPAC) 종목은 바스켓에 담겨 있더라도 시세 관찰만 허용되고 신규 자동 매수가 원천 차단됩니다."
                        ],
                        highlightBadges: ["관리/위험 차단", "SPAC 차단"]
                    )
                ]
            ),
            DocTopicPage(
                id: "strategy-manual",
                category: "Trading Engine · 전략·수동주문",
                title: "매매 전략 알고리즘 및 10호가 수동주문",
                symbolName: "waveform.path.ecg",
                heroSummary: "기준 분봉(1·3·5분봉) 이평선 각도·수급 방어력 자동매매와 10호가창 클릭 연동 원클릭 수동주문을 함께 제공합니다.",
                overview: "실시간 틱 스트림에서 호가잔량비, 체결강도, 가격방어율, 허수취소율 및 장중 VWAP 이격도를 계산해 진입·청산 시그널을 생성하며, 트레이더가 언제든 10호가창을 클릭해 즉시 수동 개입할 수 있습니다.",
                diagramSteps: [],
                sections: [
                    DocSectionBlock(
                        id: "algo-modes",
                        title: "주가방어력 + 이평각도 vs VWAP 돌파 + 수급추종 전략",
                        bullets: [
                            "주가방어력 전략: 호가잔량비·15초 체결강도·60초 가격방어율·5초 내 허수호가 취소율 필터와 기준 분봉 이평 각도를 결합해 진입합니다.",
                            "VWAP 돌파 전략: 기관 평균 매수단가인 장중 VWAP 상향 돌파 및 적정 이격도 내에서 진입하고, VWAP 하향 이탈 시 추세 훼손으로 판단해 청산합니다.",
                            "이평선 각도 기준 분봉 선택: MA3·MA5·MA20 기울기(°)를 1분봉·3분봉·5분봉(기본값: 3분봉) 중 선택해 정밀하게 튜닝할 수 있습니다."
                        ],
                        highlightBadges: ["3분봉 기본", "트레일링 스탑"]
                    ),
                    DocSectionBlock(
                        id: "manual-order",
                        title: "실시간 10호가창 클릭 연동 & 원클릭 수동 매수·매도",
                        bullets: [
                            "각 종목 카드의 10단계 호가창에서 원하는 가격 행을 클릭하면 하단 [수동 주문] 단가 입력칸에 해당 호가가 즉시 세팅됩니다.",
                            "지정가/시장가 전환, 매수 25%·50%·최대 / 보유 50%·전량 빠른 수량 버튼을 지원하며, 수동 체결 내역도 계좌 잔고와 매매일지(CSV)에 즉시 합산됩니다."
                        ],
                        highlightBadges: ["10호가 클릭", "지정가/시장가"]
                    )
                ]
            ),

            DocTopicPage(
                id: "market-regime-sentiment",
                category: "Trading Engine · 전략·수동주문",
                title: "2단 시황국면 급락 방어 & 매매심리 필터",
                symbolName: "shield.checkered",
                heroSummary: "코스피·코스닥 '급락 경계' 시 해당 시장 신규 매수를 자동 보류하고, 0~100점 매매심리 지수로 상투 추격과 투매 손실을 방어합니다.",
                overview: "개별 종목의 호가 강도뿐만 아니라 거시 시장(코스피·코스닥·나스닥 선물·반도체 지수)의 실시간 국면을 결합해 하락장 뇌동매매를 원천 차단합니다.",
                diagramSteps: [],
                sections: [
                    DocSectionBlock(
                        id: "crash-guard",
                        title: "상단 2단 고정폭 시황 바 & 코스피·코스닥 '급락 경계' 자동 방어",
                        bullets: [
                            "상단 2단 시황 바에서 코스피·코스닥 5단계 시장 국면(강세 상승장 · 상승장 · 횡보/혼조 · 하락장 · 급락 경계)과 국내·미국·반도체 6대 지수를 실시간 추적합니다.",
                            "코스피 또는 코스닥이 '급락 경계' 국면으로 판정되면 해당 시장 소속 종목의 신규 자동 매수 진입이 자동으로 보류됩니다."
                        ],
                        highlightBadges: ["급락 경계 방어", "6대 지수"]
                    ),
                    DocSectionBlock(
                        id: "sentiment-wall",
                        title: "시장참여자 매매심리(0~100점) & 공매도 매도벽 선제 청산",
                        bullets: [
                            "공격성·신뢰도·탄력성·긴급성을 결합한 매매심리 지수로 극단적 FOMO 과열 상투(88점 이상) 진입을 차단하고, 패닉 투매(20점 이하) 급락 시 선제 청산합니다.",
                            "보유 중 총 매도잔량이 매수잔량 대비 설정 배수(예: 2.5배) 이상 급증하면 공매도·프로그램 매도벽 출회로 판단해 즉시 청산합니다."
                        ],
                        highlightBadges: ["FOMO 차단", "매도벽 청산"]
                    )
                ]
            ),
            DocTopicPage(
                id: "risk-capital",
                category: "Risk & Analytics · 자금·성과·로그",
                title: "자금 통제 · 보유종목 테이블 · 비상 안전장치",
                symbolName: "lock.shield",
                heroSummary: "상단 헤더 인라인 자금 통제, 엑셀형 고정 헤더 보유종목 테이블 및 일일 손실한도 서킷브레이커로 원금을 보호합니다.",
                overview: "모든 주문은 CashOrderGuard(미수 차단 및 투입한도 검증)와 DailyRiskGuard(일일 최대 손실 한도)의 이중 검증을 통과한 경우에만 실행됩니다.",
                diagramSteps: [],
                sections: [
                    DocSectionBlock(
                        id: "header-controls",
                        title: "상단 인라인 자금 통제 & 엑셀형 보유종목 테이블",
                        bullets: [
                            "상단 헤더에서 종목당 투입한도액, 일일 손실한도(기본 150,000원), 미수차단 체크박스를 즉시 수정·적용할 수 있습니다.",
                            "보유 종목 테이블은 최상단 고정 컬럼 헤더와 종목명(코드) 한 줄 행으로 보유수량·매수평균가·현재가·매수금액·평가금액·추정거래비용·평가손익·수익률을 실시간 표시합니다."
                        ],
                        highlightBadges: ["미수차단", "추정거래비용"]
                    ),
                    DocSectionBlock(
                        id: "circuit-breaker",
                        title: "일일 최대 손실 서킷브레이커 · 전량 청산 · KILL SWITCH",
                        bullets: [
                            "당일 누적 세후 실현손실이 일일 손실한도에 도달하면 잔여 포지션을 전량 시장가 청산하고 자동매매를 즉시 차단합니다.",
                            "상단 [전량 청산]은 보유 주식을 즉시 현금화하며, 빨간색 [KILL SWITCH]는 모든 신규·진행 주문을 즉각 봉쇄합니다."
                        ],
                        highlightBadges: ["일일 손실컷", "KILL SWITCH"]
                    )
                ]
            ),
            DocTopicPage(
                id: "analytics-logs",
                category: "Risk & Analytics · 자금·성과·로그",
                title: "정량 성과 리포트(MDD·기대값) & API 호출 로그",
                symbolName: "chart.xyaxis.line",
                heroSummary: "당일 및 누적 CSV 매매일지 통합 정량 성과 분석(승률·손익비·Profit Factor·MDD·기대값·Equity Curve)과 REST API 호출 URL 로깅을 제공합니다.",
                overview: "단순 수익금 합계를 넘어 전문 펀드매니저 수준의 리스크 대비 수익 지표와 실제 서버 통신 URL 전문을 투명하게 검증할 수 있습니다.",
                diagramSteps: [],
                sections: [
                    DocSectionBlock(
                        id: "quant-report",
                        title: "당일 & 누적 CSV 통합 정량 성과 리포트 ([매매 일지 & 성과 리포트])",
                        bullets: [
                            "[당일 실시간]과 [누적 전체 (CSV 통합)] 모드를 전환해 저장 폴더(~/Documents/KiwoomDayTrader_Journals)의 모든 과거 일지를 통합 분석할 수 있습니다.",
                            "누적 실현손익, 승률, 손익비(Payoff Ratio), Profit Factor, 최대낙폭(MDD)·최대 연패, 1회 매매 기대값(Expectancy) 및 누적 실현손익 곡선(Equity Curve) 차트를 제공합니다."
                        ],
                        highlightBadges: ["MDD · 기대값", "Equity Curve"]
                    ),
                    DocSectionBlock(
                        id: "api-url-logging",
                        title: "REST API 호출기록 로깅 ([시스템 설정] > API 호출기록 로깅)",
                        bullets: [
                            "스위치를 켜두면 토큰 발급(au10001), 계좌 조회(kt00004), 주식 주문·취소(kt10000/1/3), 종목 조회(ka10001/99) 호출 시 최종 조립된 전체 URL(baseURL + endpoint)과 요청·응답 내역이 [시스템 로그]에 실시간 기록됩니다."
                        ],
                        highlightBadges: ["baseURL + endpoint", "실시간 추적"]
                    )
                ]
            )
        ]
    }
}

