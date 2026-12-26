// ============================================================================
// 파일명: KiwoomConfig.swift
// 생성일시: 2026-12-25 20:16:00
// 설명: SystemSettingsStore에서 동적으로 서버 URL과 WebSocket 접속 경로를 조립해 제공하는 설정 브릿지 모듈
// ============================================================================

import Foundation

/// 키움증권 REST API 및 WebSocket 동적 엔드포인트 제공 열거형
nonisolated enum KiwoomConfig {
    static var productionRestBaseURL: String { SystemSettingsStore.current.productionRestBaseURL }
    static var mockRestBaseURL: String { SystemSettingsStore.current.mockRestBaseURL }
    
    static var productionWebSocketURL: String { SystemSettingsStore.current.productionWebSocketURL }
    static var mockWebSocketURL: String { SystemSettingsStore.current.mockWebSocketURL }
    
    static var tokenEndpoint: String { SystemSettingsStore.current.tokenEndpoint }
    static var orderEndpoint: String { SystemSettingsStore.current.orderEndpoint }
    static var accountEndpoint: String { SystemSettingsStore.current.accountEndpoint }
    static var chartEndpoint: String { SystemSettingsStore.current.chartEndpoint }
    static var stockInfoEndpoint: String { SystemSettingsStore.current.stockInfoEndpoint }
    
    /// 실전투자 / 모의투자 구분에 따른 현재 설정된 REST API 기본 도메인을 반환하는 메서드
    static func baseURL(isMockTrading: Bool) -> String {
        let settings = SystemSettingsStore.current
        let raw = isMockTrading ? settings.mockRestBaseURL : settings.productionRestBaseURL
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    /// 실전투자 / 모의투자 구분에 따른 WebSocket 접속 전체 URL(/api/dostk/websocket 포함)을 반환하는 메서드
    static func webSocketURL(isMockTrading: Bool) -> String {
        let settings = SystemSettingsStore.current
        let raw = isMockTrading ? settings.mockWebSocketURL : settings.productionWebSocketURL
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("/api/dostk/websocket") {
            return trimmed
        }
        return trimmed + "/api/dostk/websocket"
    }
}
