// ============================================================================
// 파일명: TradeNotificationService.swift
// 생성일시: 2026-12-25 21:58:00
// 설명: Swift 6 엄격 동시성 준수 async/await 기반으로 macOS 알림 배너와 시스템 효과음을 출력하는 인프라 모듈
// ============================================================================

import Foundation
import UserNotifications
import AppKit

/// macOS 알림 배너 및 시스템 효과음 출력 서비스 클래스
@MainActor
final class TradeNotificationService {
    enum AlertCategory {
        case buyExecuted
        case sellProfitExecuted
        case sellLossExecuted
        case emergencyOrRiskBreach
    }
    
    static let shared = TradeNotificationService()
    private var isAuthorized: Bool = false
    
    private init() {}
    
    /// 앱 실행 시 Swift 6 동시성 안전 방식으로 macOS 시스템 알림 권한을 요청하는 메서드
    func requestAuthorizationIfNeeded() {
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            self.isAuthorized = granted
        }
    }
    
    /// 매매 및 리스크 이벤트 발생 시 상황별 효과음을 재생하고 macOS 알림 배너를 발송하는 메서드
    func notify(category: AlertCategory, title: String, body: String) {
        playSystemSound(for: category)
        
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
    
    /// 이벤트 성격에 따라 구분되는 macOS 내장 효과음을 즉시 재생하는 내부 헬퍼 메서드
    private func playSystemSound(for category: AlertCategory) {
        let soundName: String
        switch category {
        case .buyExecuted:
            soundName = "Glass"
        case .sellProfitExecuted:
            soundName = "Hero"
        case .sellLossExecuted:
            soundName = "Basso"
        case .emergencyOrRiskBreach:
            soundName = "Sosumi"
        }
        NSSound(named: NSSound.Name(soundName))?.play()
    }
}
