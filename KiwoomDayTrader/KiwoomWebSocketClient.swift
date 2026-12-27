// ============================================================================
// 파일명: KiwoomWebSocketClient.swift
// 설명: 키움 실시간 WebSocket(0B 체결 · 0D 10호가 · 00 주문체결 · 04 잔고 · 0J 업종지수) 수신 및 파싱 클라이언트 모듈
// 변경이력:
// 1. 2026-12-26 01:36, 키움 실시간 WebSocket(0B 체결 · 0D 10단계 호가잔량) 스트림 수신 및 10호가 파싱 구현
// 2. 2026-12-27 09:58, 실시간 주문체결(00) 및 잔고(04) 통보 구독·파싱 및 executionNoticeStream() 추가
// 3. 2026-12-27 10:52, 코스피(001)·코스닥(101)·코스피200(201) 실시간 업종지수(0J) 구독·파싱 및 sectorIndexStream() 추가
// ============================================================================

import Foundation

/// 키움 REST WebSocket 실시간 시세·10호가·주문체결통보·업종지수 수신 클라이언트 액터
actor KiwoomWebSocketClient: MarketStreamProtocol {
    private let isMockTrading: Bool
    private let authManager: AuthManagingProtocol
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveLoopTask: Task<Void, Never>?
    private var continuation: AsyncStream<MarketTickSnapshot>.Continuation?
    private var noticeContinuation: AsyncStream<OrderExecutionNotice>.Continuation?
    private var sectorContinuation: AsyncStream<SectorIndexTick>.Continuation?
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
    
    /// 실시간 주문체결(00) 및 잔고(04) 통보 스트림을 반환하는 메서드
    func executionNoticeStream() async -> AsyncStream<OrderExecutionNotice> {
        noticeContinuation?.finish()
        let (stream, cont) = AsyncStream<OrderExecutionNotice>.makeStream()
        self.noticeContinuation = cont
        return stream
    }
    
    /// 실시간 업종지수(0J: 코스피 001 · 코스닥 101 · 코스피200 201) 스트림을 반환하는 메서드
    func sectorIndexStream() async -> AsyncStream<SectorIndexTick> {
        sectorContinuation?.finish()
        let (stream, cont) = AsyncStream<SectorIndexTick>.makeStream()
        self.sectorContinuation = cont
        return stream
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
        
        let wsURLString = KiwoomConfig.webSocketURL(isMockTrading: isMockTrading)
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
    /// 관심종목 체결(0B)·10호가(0D), 업종지수(0J: 001·101·201) 및 계좌 주문체결(00)·잔고(04) 구독을 등록하는 메서드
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
                ],
                [
                    "item": ["001", "101", "201"],
                    "type": ["0J"]
                ],
                [
                    "item": [""],
                    "type": ["00", "04"]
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
        noticeContinuation?.finish()
        noticeContinuation = nil
        sectorContinuation?.finish()
        sectorContinuation = nil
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
            guard let values = entry["values"] as? [String: Any] else { continue }
            
            if type == "0D", !cleanSymbol.isEmpty {
                parseOrderBookValues(symbol: cleanSymbol, values: values)
            } else if type == "0B", !cleanSymbol.isEmpty {
                if let tick = parseTradeTickValues(symbol: cleanSymbol, values: values) {
                    continuation?.yield(tick)
                }
            } else if type == "0J", !cleanSymbol.isEmpty {
                if let sectorTick = parseSectorIndexTick(sectorCode: cleanSymbol, values: values) {
                    sectorContinuation?.yield(sectorTick)
                }
            } else if type == "00" || type == "04" {
                if let notice = parseExecutionOrBalanceNotice(type: type, itemSymbol: cleanSymbol, values: values) {
                    noticeContinuation?.yield(notice)
                }
            }
        }
    }
    /// 키움 실시간 업종지수(0J) 패킷에서 현재지수(10), 전일대비(11), 등락률(12)을 파싱하는 메서드
    private func parseSectorIndexTick(sectorCode: String, values: [String: Any]) -> SectorIndexTick? {
        let rawPrice = parseDouble(values["10"])
        let price = abs(rawPrice)
        guard price > 0 else { return nil }
        
        let change = parseDouble(values["11"])
        let changePercent = parseDouble(values["12"])
        
        return SectorIndexTick(
            sectorCode: sectorCode,
            price: price,
            change: change,
            changePercent: changePercent,
            timestamp: Date()
        )
    }
    
    /// 키움 실시간 주문체결(00) 및 잔고(04) 통보 패킷을 파싱하는 메서드
    private func parseExecutionOrBalanceNotice(
        type: String,
        itemSymbol: String,
        values: [String: Any]
    ) -> OrderExecutionNotice? {
        let rawCode = ((values["9001"] as? String) ?? itemSymbol)
            .replacingOccurrences(of: "_NX", with: "")
            .replacingOccurrences(of: "_AL", with: "")
            .replacingOccurrences(of: "A", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawCode.isEmpty else { return nil }
        
        let stockName = (values["302"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let orderNo = (values["9203"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let sideFlag = (values["907"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let side: OrderRequest.Side? = (sideFlag == "1") ? .sell : ((sideFlag == "2") ? .buy : nil)
        
        let filledQty = abs(parseInt(values["911"]))
        let filledPrice = abs(parseInt(values["910"]))
        let holdingQty: Int? = values["930"] != nil ? abs(parseInt(values["930"])) : nil
        let avgBuyPrice: Int? = values["931"] != nil ? abs(parseInt(values["931"])) : nil
        let depositVal = abs(parseInt(values["951"] ?? values["950"]))
        let availableDeposit: Int? = depositVal > 0 ? depositVal : nil
        
        return OrderExecutionNotice(
            noticeType: type,
            orderNumber: orderNo,
            symbol: rawCode,
            stockName: stockName,
            side: side,
            filledQuantity: filledQty,
            filledPrice: filledPrice,
            holdingQuantity: holdingQty,
            averageBuyPrice: avgBuyPrice,
            availableDeposit: availableDeposit,
            timestamp: Date()
        )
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
    
    private func parseDouble(_ raw: Any?) -> Double {
        if let doubleVal = raw as? Double { return doubleVal }
        if let intVal = raw as? Int { return Double(intVal) }
        if let strVal = raw as? String {
            let cleaned = strVal.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
            return Double(cleaned) ?? 0.0
        }
        return 0.0
    }
}
