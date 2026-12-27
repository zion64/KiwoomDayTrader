// ============================================================================
// 파일명: ApiRateLimiter.swift
// 설명: 모의투자(초당 1회) 및 실전투자(초당 5회) 유량 제한을 준수하면서 손절·익절 매도를 최우선 통과시키는 우선순위 스로틀링 액터 모듈
// 변경이력:
// 1. 2026-12-25 14:20, ContinuousClock 기반 최소 호출 간격 스로틀링 액터 구현
// 2. 2026-12-27 09:25, 우선순위 대기열(Priority Queue) 스케줄러 도입으로 매도·취소 요청이 매수·조회 대기를 추월하여 즉시 실행되도록 개선
// ============================================================================

import Foundation

/// 우선순위 대기열 기반 API 호출 간격 제어(Priority Throttling) 액터
actor ApiRateLimiter: RateLimitingProtocol {
    private struct QueuedWaiter {
        let id: UUID
        let priority: ApiRequestPriority
        let sequence: UInt64
        let continuation: CheckedContinuation<Void, Error>
    }
    
    private let minimumInterval: TimeInterval
    private var lastExecutionTime: ContinuousClock.Instant?
    private let clock = ContinuousClock()
    
    private var waiters: [QueuedWaiter] = []
    private var nextSequence: UInt64 = 0
    private var isProcessingQueue: Bool = false
    
    init(minimumInterval: TimeInterval) {
        self.minimumInterval = minimumInterval
    }
    
    /// 투자 환경(모의/실전)에 맞춰 여유 마진이 포함된 기본 유량 제한기를 생성하는 팩토리 메서드
    static func forEnvironment(isMockTrading: Bool) -> ApiRateLimiter {
        let interval: TimeInterval = isMockTrading ? 1.05 : 0.22
        return ApiRateLimiter(minimumInterval: interval)
    }
    
    /// 요청 우선순위(.criticalSell > .normalBuy > .backgroundQuery)에 따라 실행 슬롯을 획득하는 메서드
    func acquireSlot(priority: ApiRequestPriority) async throws {
        try Task.checkCancellation()
        
        // 대기열이 비어 있고 직전 호출로부터 최소 간격이 이미 경과했다면 대기 없이 즉시 승인
        if waiters.isEmpty && !isProcessingQueue && remainingWaitNanoseconds() == 0 {
            lastExecutionTime = clock.now
            return
        }
        
        let waiterID = UUID()
        let seq = nextSequence
        nextSequence &+= 1
        
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let item = QueuedWaiter(
                    id: waiterID,
                    priority: priority,
                    sequence: seq,
                    continuation: continuation
                )
                waiters.append(item)
                triggerSchedulerIfNeeded()
            }
        } onCancel: {
            Task {
                await self.cancelWaiter(id: waiterID)
            }
        }
    }
    
    /// 대기열 스케줄러 루프가 실행 중이 아니면 시작하는 내부 메서드
    private func triggerSchedulerIfNeeded() {
        guard !isProcessingQueue, !waiters.isEmpty else { return }
        isProcessingQueue = true
        Task {
            await self.runQueueScheduler()
        }
    }
    
    /// 최소 호출 간격이 지날 때마다 현재 대기열에서 가장 높은 우선순위 요청 1건을 꺼내 승인하는 스케줄러 루프
    private func runQueueScheduler() async {
        defer {
            isProcessingQueue = false
            if !waiters.isEmpty {
                triggerSchedulerIfNeeded()
            }
        }
        
        while !waiters.isEmpty {
            let waitNs = remainingWaitNanoseconds()
            if waitNs > 0 {
                try? await Task.sleep(nanoseconds: waitNs)
            }
            
            guard let bestIdx = pickHighestPriorityIndex() else { break }
            let nextWaiter = waiters.remove(at: bestIdx)
            lastExecutionTime = clock.now
            nextWaiter.continuation.resume()
        }
    }
    
    /// 대기열에서 가장 높은 우선순위(동일 우선순위 시 먼저 들어온 순서) 인덱스를 반환하는 헬퍼 메서드
    private func pickHighestPriorityIndex() -> Int? {
        guard !waiters.isEmpty else { return nil }
        var bestIndex = 0
        for idx in 1..<waiters.count {
            let candidate = waiters[idx]
            let currentBest = waiters[bestIndex]
            if candidate.priority < currentBest.priority {
                bestIndex = idx
            } else if candidate.priority == currentBest.priority && candidate.sequence < currentBest.sequence {
                bestIndex = idx
            }
        }
        return bestIndex
    }
    
    /// 취소된 태스크의 대기 항목을 제거하고 CancellationError로 종료하는 헬퍼 메서드
    private func cancelWaiter(id: UUID) {
        guard let idx = waiters.firstIndex(where: { $0.id == id }) else { return }
        let removed = waiters.remove(at: idx)
        removed.continuation.resume(throwing: CancellationError())
    }
    
    /// 직전 호출 시각 대비 추가로 대기해야 하는 나노초를 계산하는 헬퍼 메서드
    private func remainingWaitNanoseconds() -> UInt64 {
        guard let lastTime = lastExecutionTime else { return 0 }
        let now = clock.now
        let elapsed = lastTime.duration(to: now)
        let elapsedSeconds = Double(elapsed.components.seconds)
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000_000.0
        
        guard elapsedSeconds < minimumInterval else { return 0 }
        let waitSeconds = minimumInterval - elapsedSeconds
        return UInt64(waitSeconds * 1_000_000_000)
    }
}
