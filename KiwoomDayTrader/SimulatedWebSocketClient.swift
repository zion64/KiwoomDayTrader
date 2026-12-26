// ============================================================================
// 파일명: SimulatedWebSocketClient.swift
// 생성일시: 2026-12-25 14:52:00
// 설명: 휴장일 리플레이 모드에서 바스켓 종목의 가상 체결 및 호가 틱 데이터를 주기적으로 방출하는 스트림 구현체 모듈
// ============================================================================

import Foundation

/// 가상 시세 리플레이 스트림 클라이언트 액터
actor SimulatedWebSocketClient: MarketStreamProtocol {
    private let environment: SimulatedMarketEnvironment
    private let tickIntervalNanoseconds: UInt64
    private var streamContinuation: AsyncStream<MarketTickSnapshot>.Continuation?
    private var generatorTask: Task<Void, Never>?
    private var subscribedSymbols: [String] = []
    private var isStreaming: Bool = false
    
    init(
        environment: SimulatedMarketEnvironment,
        tickIntervalSeconds: Double = 0.35
    ) {
        self.environment = environment
        self.tickIntervalNanoseconds = UInt64(tickIntervalSeconds * 1_000_000_000)
    }
    
    /// 가상 틱 생성 루프를 시작하고 AsyncStream을 반환하는 메서드
    func connectAndStream() async -> AsyncStream<MarketTickSnapshot> {
        let (stream, continuation) = AsyncStream<MarketTickSnapshot>.makeStream()
        self.streamContinuation = continuation
        self.isStreaming = true
        
        generatorTask = Task { [weak self] in
            await self?.runGenerationLoop()
        }
        return stream
    }
    
    /// 리플레이할 관심종목 바스켓을 등록하는 메서드
    func subscribe(symbols: [String]) async throws {
        self.subscribedSymbols = symbols
        await environment.prepareSymbols(symbols)
    }
    
    /// 가상 시세 생성 루프를 중지하고 스트림을 종료하는 메서드
    func disconnect() async {
        isStreaming = false
        generatorTask?.cancel()
        generatorTask = nil
        streamContinuation?.finish()
        streamContinuation = nil
    }
    
    /// 등록된 바스켓 종목들을 순회하며 주기적으로 가상 틱을 생성·방출하는 내부 루프 메서드
    private func runGenerationLoop() async {
        while isStreaming && !Task.isCancelled {
            for symbol in subscribedSymbols {
                let tick = await environment.generateNextTick(for: symbol)
                streamContinuation?.yield(tick)
            }
            try? await Task.sleep(nanoseconds: tickIntervalNanoseconds)
        }
    }
}
