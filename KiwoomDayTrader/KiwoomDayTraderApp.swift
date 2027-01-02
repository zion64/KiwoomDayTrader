// [KiwoomDayTraderApp.swift - 블럭 1/2]
// ============================================================================
// 파일명: KiwoomDayTraderApp.swift
// 설명: 앱 진입점, 전역 글꼴 배율 단축키, 메뉴바 사용자 가이드, 휴장일 동기화 및 앱 종료 시 토큰 폐기(au10002) 델리게이트 모듈
// 변경이력:
// 1. 2026-12-26 00:42, 앱 진입점, 전역 글꼴 배율 단축키 및 메뉴바 사용자 가이드 연동
// 2. 2026-12-27 12:25, 앱 최초 실행 시 하루 1회 한국천문연구원(KASI) 특일 정보 OpenAPI 자동 동기화 연결
// 3. 2026-12-31 19:52, NSApplicationDelegateAdaptor 연동으로 앱 정상 종료 시 WebSocket 종료 및 OAuth 토큰 폐기(au10002) 완료 보장
// 4. 2027-01-01 11:46, 앱 시작 시 공식 키움 API 명세 변경 여부를 확인하도록 연결
// 5. 2027-01-02 12:42, Copilot, 종료 시 감사 로그 대기열 정리 제한시간 초과를 시스템 로그에 표시
// ============================================================================

import SwiftUI
import AppKit

/// macOS 앱 종료 생명주기(applicationWillTerminate)에서 OAuth 토큰 명시적 폐기(au10002)를 조율하는 델리게이트 클래스
@MainActor
final class KiwoomDayTraderAppDelegate: NSObject, NSApplicationDelegate {
    weak var dependencyContainer: AppDependencyContainer?
    
    func applicationWillTerminate(_ notification: Notification) {
        guard let container = dependencyContainer else { return }
        let semaphore = DispatchSemaphore(value: 0)
        
        Task.detached(priority: .userInitiated) {
            await container.performGracefulTerminationCleanup()
            semaphore.signal()
        }
        
        let deadline = Date().addingTimeInterval(2.5)
        var completed = false
        while Date() < deadline {
            if semaphore.wait(timeout: .now()) == .success {
                completed = true
                break
            }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        if !completed && semaphore.wait(timeout: .now()) == .timedOut {
            OSLogSink().write(level: .critical, category: .audit, message: "종료 정리가 제한시간을 초과했습니다. 대기 중인 감사 로그가 저장되지 않았을 수 있습니다.")
        }
    }
}

// [KiwoomDayTraderApp.swift - 블럭 2/2]
/// 키움 REST API 기반 국내주식 데이 트레이딩 macOS 앱 진입점 구조체
@main
struct KiwoomDayTraderApp: App {
    @NSApplicationDelegateAdaptor(KiwoomDayTraderAppDelegate.self) private var appDelegate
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
            .onAppear {
                appDelegate.dependencyContainer = container
            }
            .task {
                await KRXHolidayStore.shared.syncFromKasiOpenApiIfNeeded(force: false)
            }
            .task {
                await container.apiSpecMonitor.checkIfNeeded()
            }
            .task {
                await container.webSocketAPISpecMonitor.checkIfNeeded()
            }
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

