// ============================================================================
// 파일명: SimulatedWebSocketClient.swift
// 설명: 실시간 시세 수신 중 바스켓에 새로 추가된 종목도 즉시 준비하여 틱·10호가·체결통보·업종지수 스트림을 제공하는 모듈
// 변경이력:
// 1. 2026-12-26 17:45, 바스켓 동적 추가 대응 및 가상 틱·10호가 스트림 구현
// 2. 2026-12-27 09:58, MarketStreamProtocol의 executionNoticeStream() 규약 준수 구현 추가
// 3. 2026-12-27 10:52, MarketStreamProtocol의 sectorIndexStream() 규약 준수 구현 추가
// ============================================================================

import Foundation

/// 가상 시세 리플레이 스트림 클라이언트 액터
actor SimulatedWebSocketClient: MarketStreamProtocol {
    private let environment: SimulatedMarketEnvironment
    private let tickIntervalNanoseconds: UInt64
    private var streamContinuation: AsyncStream<MarketTickSnapshot>.Continuation?
    private var noticeContinuation: AsyncStream<OrderExecutionNotice>.Continuation?
    private var sectorContinuation: AsyncStream<SectorIndexTick>.Continuation?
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
    
    /// 시뮬레이션 환경용 체결 통보 스트림을 반환하는 메서드
    func executionNoticeStream() async -> AsyncStream<OrderExecutionNotice> {
        noticeContinuation?.finish()
        let (stream, cont) = AsyncStream<OrderExecutionNotice>.makeStream()
        self.noticeContinuation = cont
        return stream
    }
    
    /// 시뮬레이션 환경용 업종지수 스트림을 반환하는 메서드
    func sectorIndexStream() async -> AsyncStream<SectorIndexTick> {
        sectorContinuation?.finish()
        let (stream, cont) = AsyncStream<SectorIndexTick>.makeStream()
        self.sectorContinuation = cont
        return stream
    }
    
    /// 가상 틱 생성 루프를 시작하고 AsyncStream을 반환하는 메서드
    func connectAndStream() async -> AsyncStream<MarketTickSnapshot> {
        await disconnect()
        
        let (stream, continuation) = AsyncStream<MarketTickSnapshot>.makeStream()
        self.streamContinuation = continuation
        self.isStreaming = true
        
        if !subscribedSymbols.isEmpty {
            await environment.prepareSymbols(subscribedSymbols)
        }
        
        generatorTask = Task { [weak self] in
            await self?.runGenerationLoop()
        }
        return stream
    }
    
    /// 리플레이할 관심종목 바스켓을 동적으로 갱신하고 새 종목의 초기 기준가·국면을 즉시 준비하는 메서드
    func subscribe(symbols: [String]) async throws {
        await environment.prepareSymbols(symbols)
        self.subscribedSymbols = symbols
    }
    
    /// 가상 시세 생성 루프를 중지하고 스트림을 종료하는 메서드
    func disconnect() async {
        isStreaming = false
        generatorTask?.cancel()
        generatorTask = nil
        streamContinuation?.finish()
        streamContinuation = nil
        noticeContinuation?.finish()
        noticeContinuation = nil
        sectorContinuation?.finish()
        sectorContinuation = nil
    }
    
    /// 최신 바스켓 종목 스냅샷을 매 주기마다 읽어 가상 틱을 생성·방출하는 내부 루프 메서드
    private func runGenerationLoop() async {
        while isStreaming && !Task.isCancelled {
            let activeSymbols = self.subscribedSymbols
            for symbol in activeSymbols {
                guard isStreaming && !Task.isCancelled else { break }
                let tick = await environment.generateNextTick(for: symbol)
                streamContinuation?.yield(tick)
            }
            try? await Task.sleep(nanoseconds: tickIntervalNanoseconds)
        }
    }
}
