// ============================================================================
// 파일명: ApiRateLimiter.swift
// 생성일시: 2026-12-25 14:20:00
// 설명: 모의투자(초당 1회) 및 실전투자(초당 5회) 유량 제한을 초과하지 않도록 요청 간 최소 간격을 보장하는 스로틀링 액터 모듈
// ============================================================================

import Foundation

/// 연속 시간 기반 API 호출 간격 제어(Throttling) 액터
actor ApiRateLimiter: RateLimitingProtocol {
    private let minimumInterval: TimeInterval
    private var lastExecutionTime: ContinuousClock.Instant?
    private let clock = ContinuousClock()
    
    init(minimumInterval: TimeInterval) {
        self.minimumInterval = minimumInterval
    }
    
    /// 투자 환경(모의/실전)에 맞춰 여유 마진이 포함된 기본 유량 제한기를 생성하는 팩토리 메서드
    static func forEnvironment(isMockTrading: Bool) -> ApiRateLimiter {
        let interval: TimeInterval = isMockTrading ? 1.05 : 0.22
        return ApiRateLimiter(minimumInterval: interval)
    }
    
    /// 직전 호출 시각으로부터 최소 간격이 경과할 때까지 비동기로 대기한 뒤 슬롯을 승인하는 메서드
    func acquireSlot() async throws {
        let now = clock.now
        if let lastTime = lastExecutionTime {
            let elapsed = lastTime.duration(to: now)
            let elapsedSeconds = Double(elapsed.components.seconds)
                + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000_000.0
            
            if elapsedSeconds < minimumInterval {
                let waitSeconds = minimumInterval - elapsedSeconds
                let waitNanoseconds = UInt64(waitSeconds * 1_000_000_000)
                try await Task.sleep(nanoseconds: waitNanoseconds)
            }
        }
        lastExecutionTime = clock.now
    }
}
