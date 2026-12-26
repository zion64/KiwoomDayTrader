// ============================================================================
// 파일명: KiwoomDayTraderApp.swift
// 생성일시: 2026-12-26 00:42:00
// 설명: 앱 진입점, 전역 글꼴 배율 단축키(Cmd +, Cmd -, Cmd 0) 및 메뉴바 [도움말 > 사용자 가이드(Cmd ?)] 연동 모듈
// ============================================================================

import SwiftUI

/// 키움 REST API 기반 국내주식 데이 트레이딩 macOS 앱 진입점 구조체
@main
struct KiwoomDayTraderApp: App {
    @StateObject private var container = AppDependencyContainer()
    @AppStorage("appFontScale") private var appFontScale: Double = 1.0
    @State private var showUserGuideSheet: Bool = false
    
    var body: some Scene {
        WindowGroup("키움 국내주식 데이 트레이딩 자동매매") {
            TradingDashboardView(
                container: container,
                coordinator: container.coordinator,
                scheduler: container.scheduler
            )
            .environment(\.appFontScale, appFontScale)
            .frame(minWidth: 1240, minHeight: 800)
            .sheet(isPresented: $showUserGuideSheet) {
                UserGuideSheetView()
                    .environment(\.appFontScale, appFontScale)
            }
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1440, height: 920)
        .commands {
            CommandMenu("보기") {
                Button("글자 크게") {
                    appFontScale = min(1.50, ((appFontScale + 0.1) * 10).rounded() / 10)
                }
                .keyboardShortcut("+", modifiers: [.command])
                
                Button("글자 작게") {
                    appFontScale = max(0.85, ((appFontScale - 0.1) * 10).rounded() / 10)
                }
                .keyboardShortcut("-", modifiers: [.command])
                
                Divider()
                
                Button("기본 글자 크기 (100%)") {
                    appFontScale = 1.0
                }
                .keyboardShortcut("0", modifiers: [.command])
            }
            
            CommandGroup(replacing: .help) {
                Button("키움 데이 트레이딩 사용자 가이드") {
                    showUserGuideSheet = true
                }
                .keyboardShortcut("?", modifiers: [.command])
            }
        }
    }
}
