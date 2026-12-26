// ============================================================================
// 파일명: KiwoomWebSocketClient.swift
// 생성일시: 2026-12-26 01:36:00
// 설명: 키움 실시간 WebSocket(0B 체결 · 0D 10단계 호가잔량) 스트림 수신 및 10호가 파싱 클라이언트 모듈
// ============================================================================

import Foundation

/// 키움 REST WebSocket 실시간 시세·10호가 수신 클라이언트 액터
actor KiwoomWebSocketClient: MarketStreamProtocol {
    private let isMockTrading: Bool
    private let authManager: AuthManagingProtocol
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveLoopTask: Task<Void, Never>?
    private var continuation: AsyncStream<MarketTickSnapshot>.Continuation?
    private var isConnected: Bool = false
    
    private var lastPriceMap: [String: Int] = [:]
    private var bestAskMap: [String: Int] = [:]
    private var bestBidMap: [String: Int] = [:]
    private var totalAskVolMap: [String: Int] = [:]
    private var totalBidVolMap: [String: Int] = [:]
    private var askLevelsMap: [String: [OrderBookLevel]] = [:]
    private var bidLevelsMap: [String: [OrderBookLevel]] = [:]
    
    init(isMockTrading: Bool, authManager: AuthManagingProtocol) {
        self.isMockTrading = isMockTrading
        self.authManager = authManager
    }
    
    /// WebSocket 서버에 연결하고 로그인 패킷을 전송한 뒤 실시간 틱 스트림을 반환하는 메서드
    func connectAndStream() async -> AsyncStream<MarketTickSnapshot> {
        await disconnect()
        
        let (stream, cont) = AsyncStream<MarketTickSnapshot>.makeStream()
        self.continuation = cont
        
        guard let token = try? await authManager.getValidToken() else {
            cont.finish()
            return stream
        }
        
        let wsURLString = KiwoomConfig.webSocketURL(isMockTrading: isMockTrading) + "/api/dostk/websocket"
        guard let url = URL(string: wsURLString) else {
            cont.finish()
            return stream
        }
        
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        
        let task = URLSession.shared.webSocketTask(with: request)
        self.webSocketTask = task
        task.resume()
        self.isConnected = true
        
        let loginPayload: [String: Any] = [
            "trnm": "LOGIN",
            "token": token
        ]
        try? await sendJSON(loginPayload, on: task)
        
        self.receiveLoopTask = Task { [weak self] in
            await self?.runReceiveLoop(task: task)
        }
        
        return stream
    }
    
    /// 지정된 관심종목 바스켓의 실시간 체결(0B) 및 10단계 호가잔량(0D) 구독을 등록하는 메서드
    func subscribe(symbols: [String]) async throws {
        guard let task = webSocketTask, isConnected, !symbols.isEmpty else { return }
        
        let exchangeOption = SystemSettingsStore.current.exchangeOption
        let formattedSymbols = symbols.map { exchangeOption.formatChartSymbol($0) }
        
        let subscribePayload: [String: Any] = [
            "trnm": "REG",
            "grp_no": "1",
            "refresh": "1",
            "data": [
                [
                    "item": formattedSymbols,
                    "type": ["0B", "0D"]
                ]
            ]
        ]
        try await sendJSON(subscribePayload, on: task)
    }
    
    /// WebSocket 연결과 수신 루프를 안전하게 종료하는 메서드
    func disconnect() async {
        isConnected = false
        receiveLoopTask?.cancel()
        receiveLoopTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        continuation?.finish()
        continuation = nil
    }
    
    private func sendJSON(_ object: [String: Any], on task: URLSessionWebSocketTask) async throws {
        let data = try JSONSerialization.data(withJSONObject: object)
        guard let text = String(data: data, encoding: .utf8) else { return }
        try await task.send(.string(text))
    }
    
    private func runReceiveLoop(task: URLSessionWebSocketTask) async {
        while isConnected && !Task.isCancelled {
            do {
                let message = try await task.receive()
                switch message {
                case .string(let text):
                    await handleIncomingText(text, task: task)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        await handleIncomingText(text, task: task)
                    }
                @unknown default:
                    break
                }
            } catch {
                break
            }
        }
    }
    
    private func handleIncomingText(_ text: String, task: URLSessionWebSocketTask) async {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        
        let trnm = (json["trnm"] as? String) ?? ""
        if trnm == "PING" {
            try? await sendJSON(["trnm": "PING"], on: task)
            return
        }
        
        guard trnm == "REAL", let dataArray = json["data"] as? [[String: Any]] else {
            return
        }
        
        for entry in dataArray {
            let type = (entry["type"] as? String) ?? ""
            let rawItem = (entry["item"] as? String) ?? ""
            let cleanSymbol = rawItem
                .replacingOccurrences(of: "_NX", with: "")
                .replacingOccurrences(of: "_AL", with: "")
                .replacingOccurrences(of: "A", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanSymbol.isEmpty, let values = entry["values"] as? [String: Any] else { continue }
            
            if type == "0D" {
                parseOrderBookValues(symbol: cleanSymbol, values: values)
            } else if type == "0B" {
                if let tick = parseTradeTickValues(symbol: cleanSymbol, values: values) {
                    continuation?.yield(tick)
                }
            }
        }
    }
    
    /// 실시간 호가잔량(0D) 패킷에서 매도 10호가~1호가 및 매수 1호가~10호가 실제 가격·잔량을 파싱하는 메서드
    private func parseOrderBookValues(symbol: String, values: [String: Any]) {
        var asksFrom1To10: [OrderBookLevel] = []
        var bidsFrom1To10: [OrderBookLevel] = []
        
        for idx in 0..<10 {
            let askPrice = abs(parseInt(values["\(41 + idx)"]))
            let askVol = abs(parseInt(values["\(61 + idx)"]))
            if askPrice > 0 {
                asksFrom1To10.append(OrderBookLevel(price: askPrice, volume: askVol))
            }
            
            let bidPrice = abs(parseInt(values["\(51 + idx)"]))
            let bidVol = abs(parseInt(values["\(71 + idx)"]))
            if bidPrice > 0 {
                bidsFrom1To10.append(OrderBookLevel(price: bidPrice, volume: bidVol))
            }
        }
        
        let bestAsk = asksFrom1To10.first?.price ?? abs(parseInt(values["41"] ?? values["27"]))
        let bestBid = bidsFrom1To10.first?.price ?? abs(parseInt(values["51"] ?? values["28"]))
        let totalAsk = abs(parseInt(values["121"]))
        let totalBid = abs(parseInt(values["125"]))
        
        if bestAsk > 0 { bestAskMap[symbol] = bestAsk }
        if bestBid > 0 { bestBidMap[symbol] = bestBid }
        if totalAsk > 0 { totalAskVolMap[symbol] = totalAsk }
        if totalBid > 0 { totalBidVolMap[symbol] = totalBid }
        if !asksFrom1To10.isEmpty { askLevelsMap[symbol] = asksFrom1To10.reversed() }
        if !bidsFrom1To10.isEmpty { bidLevelsMap[symbol] = bidsFrom1To10 }
    }
    
    /// 실시간 체결(0B) 패킷과 누적된 10단계 호가 데이터를 결합해 MarketTickSnapshot을 생성하는 메서드
    private func parseTradeTickValues(symbol: String, values: [String: Any]) -> MarketTickSnapshot? {
        let rawPrice = parseInt(values["10"])
        let currentPrice = abs(rawPrice)
        guard currentPrice > 0 else { return nil }
        
        let rawVol = parseInt(values["15"])
        let volume = max(1, abs(rawVol))
        let isBuyExecution = rawVol > 0 || rawPrice > 0
        
        lastPriceMap[symbol] = currentPrice
        let ask = bestAskMap[symbol] ?? currentPrice
        let bid = bestBidMap[symbol] ?? currentPrice
        let totalAsk = totalAskVolMap[symbol] ?? 1000
        let totalBid = totalBidVolMap[symbol] ?? 1000
        let asks = askLevelsMap[symbol] ?? []
        let bids = bidLevelsMap[symbol] ?? []
        
        return MarketTickSnapshot(
            symbol: symbol,
            timestamp: Date(),
            currentPrice: currentPrice,
            volume: volume,
            isBuyExecution: isBuyExecution,
            bestAskPrice: ask,
            bestBidPrice: bid,
            totalAskVolume: totalAsk,
            totalBidVolume: totalBid,
            askLevels: asks,
            bidLevels: bids
        )
    }
    
    private func parseInt(_ raw: Any?) -> Int {
        if let intVal = raw as? Int { return intVal }
        if let doubleVal = raw as? Double { return Int(doubleVal) }
        if let strVal = raw as? String {
            let cleaned = strVal.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
            return Int(cleaned) ?? 0
        }
        return 0
    }
}
