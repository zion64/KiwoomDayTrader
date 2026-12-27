// ============================================================================
// 파일명: MarketOverviewIndexService.swift
// 설명: WebSocket 실시간 업종지수(0J) 우선 반영 + 휴장일·장마감 후 1회 종가 조회 후 반복 REST 폴링 자동 스킵 모듈
// 변경이력:
// 1. 2026-12-26 15:52, 국내·미국 6대 핵심 지수 조회 및 코스피·코스닥 5단계 시장 국면(강세 상승장~급락 경계) 실시간 판별
// 2. 2026-12-26 18:55, 종목 소속 시장(KOSPI/KOSDAQ)의 급락 경계 국면 여부를 판정하는 isMarketCrashGuardTriggered 메서드 추가
// 3. 2026-12-27 10:20, 공유 KiwoomAuthManager(토큰 캐싱)·ApiRateLimiter(.backgroundQuery)·API 호출 URL 로깅 연동
// 4. 2026-12-27 10:52, 키움 WebSocket 실시간 업종지수(0J: 코스피 001 · 코스닥 101 · 코스피200 201) 즉시 수신 메서드(applyRealtimeSectorTick) 추가
// 5. 2026-12-27 11:08, 주말·공휴일 휴장일 및 장마감 후에는 최초 1회 종가 조회 후 30초 반복 REST 폴링 스킵 적용
// ============================================================================

import Foundation
import Combine
import SwiftUI

/// 코스피·코스닥 시장 흐름 5단계 국면 열거형
nonisolated enum MarketRegimePhase: String, Sendable, Equatable {
    case strongBull = "강세 상승장"
    case bull = "상승장"
    case neutral = "횡보/혼조"
    case bear = "하락장"
    case strongBear = "급락 경계"
    
    var badgeColor: Color {
        switch self {
        case .strongBull: return .red
        case .bull: return .orange
        case .neutral: return .secondary
        case .bear: return .blue
        case .strongBear: return .indigo
        }
    }
    
    var symbolIcon: String {
        switch self {
        case .strongBull: return "arrow.up.right.circle.fill"
        case .bull: return "arrow.up.right"
        case .neutral: return "arrow.left.and.right"
        case .bear: return "arrow.down.right"
        case .strongBear: return "exclamationmark.triangle.fill"
        }
    }
}

/// 개별 시장 지수 항목 모델
nonisolated struct MarketIndexQuote: Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    let regionLabel: String
    let price: Double
    let change: Double
    let changePercent: Double
    let isMarketClosed: Bool
    
    var formattedPrice: String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: price)) ?? String(format: "%.2f", price)
    }
    
    var formattedChange: String {
        let sign = change > 0 ? "+" : ""
        return String(format: "%@%.2f (%@%.2f%%)", sign, change, sign, changePercent)
    }
}

/// 6대 국내·해외 주요 지수 조회 및 코스피·코스닥 시장 국면 실시간 판별 클래스
@MainActor
final class MarketOverviewIndexService: ObservableObject {
    typealias ApiLogCallback = @MainActor (_ symbol: String, _ message: String, _ isError: Bool) -> Void
    
    @Published private(set) var indices: [MarketIndexQuote] = []
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var isRealtimeWebSocketActive: Bool = false
    
    private var pollingTask: Task<Void, Never>?
    private var credentialsProvider: (@MainActor () -> ApiCredentials)?
    private var sharedAuthManager: AuthManagingProtocol?
    private var sharedRateLimiter: RateLimitingProtocol?
    private var apiLogCallback: ApiLogCallback?
    private var previousPriceMap: [String: Double] = [:]
    private var lastWebSocketSectorTickTime: [String: Date] = [:]
    private var fetchedDomesticClosedCacheDate: String?
    private let seoulTimeZone = TimeZone(identifier: "Asia/Seoul")!
    
    init() {
        self.indices = [
            MarketIndexQuote(id: "KOSPI", name: "코스피 (KOSPI)", regionLabel: "KRX", price: 0, change: 0, changePercent: 0, isMarketClosed: true),
            MarketIndexQuote(id: "KOSDAQ", name: "코스닥 (KOSDAQ)", regionLabel: "KRX", price: 0, change: 0, changePercent: 0, isMarketClosed: true),
            MarketIndexQuote(id: "KPI200", name: "코스피 200", regionLabel: "KRX", price: 0, change: 0, changePercent: 0, isMarketClosed: true),
            MarketIndexQuote(id: "NQ_FUT", name: "나스닥 100 선물", regionLabel: "US Futures", price: 0, change: 0, changePercent: 0, isMarketClosed: true),
            MarketIndexQuote(id: "IXIC", name: "나스닥 종합", regionLabel: "US Market", price: 0, change: 0, changePercent: 0, isMarketClosed: true),
            MarketIndexQuote(id: "SOX", name: "필라델피아 반도체", regionLabel: "US Semi", price: 0, change: 0, changePercent: 0, isMarketClosed: true)
        ]
    }
    /// WebSocket 실시간 업종지수(0J: 001 코스피 · 101 코스닥 · 201 코스피200) 수신 시 REST 호출 없이 즉시 지수를 갱신하는 메서드
    func applyRealtimeSectorTick(_ tick: SectorIndexTick) {
        let targetId: String
        switch tick.sectorCode {
        case "001": targetId = "KOSPI"
        case "101": targetId = "KOSDAQ"
        case "201": targetId = "KPI200"
        default: return
        }
        
        guard let idx = indices.firstIndex(where: { $0.id == targetId }), tick.price > 0 else { return }
        let existing = indices[idx]
        if existing.price > 0 {
            previousPriceMap[targetId] = existing.price
        }
        
        indices[idx] = MarketIndexQuote(
            id: existing.id,
            name: existing.name,
            regionLabel: "KRX·실시간",
            price: tick.price,
            change: tick.change,
            changePercent: tick.changePercent,
            isMarketClosed: false
        )
        lastWebSocketSectorTickTime[targetId] = tick.timestamp
        self.lastUpdated = tick.timestamp
        self.isRealtimeWebSocketActive = true
    }
    
    /// 코스피("KOSPI") 또는 코스닥("KOSDAQ")의 현재 시장 국면과 등락률을 종합 판별해 반환하는 메서드
    func evaluateMarketRegime(marketId: String, basketAverageSentiment: Int? = nil) -> (phase: MarketRegimePhase, changePercent: Double, isReady: Bool) {
        guard let quote = indices.first(where: { $0.id == marketId }), quote.price > 0 else {
            return (.neutral, 0.0, false)
        }
        
        var compositeScore: Double = quote.changePercent * 10.0
        
        if let prev = previousPriceMap[marketId], prev > 0 {
            let intradayStepPct = ((quote.price - prev) / prev) * 100.0
            compositeScore += intradayStepPct * 15.0
        }
        
        if let sentiment = basketAverageSentiment {
            let sentimentBias = (Double(sentiment) - 50.0) / 10.0
            compositeScore += sentimentBias
        }
        
        let phase: MarketRegimePhase
        switch compositeScore {
        case 12.0...:
            phase = .strongBull
        case 3.0..<12.0:
            phase = .bull
        case -3.0..<3.0:
            phase = .neutral
        case -12.0..<(-3.0):
            phase = .bear
        default:
            phase = .strongBear
        }
        
        return (phase, quote.changePercent, true)
    }
    
    /// 특정 종목의 시장 구분(코스피/코스닥)을 기준으로 해당 시장이 '급락 경계' 국면인지 판정하는 메서드
    func isMarketCrashGuardTriggered(
        marketHint: String,
        basketAverageSentiment: Int? = nil
    ) -> (blocked: Bool, marketLabel: String, changePercent: Double) {
        let upper = marketHint.uppercased()
        let isKosdaq = upper.contains("KOSDAQ") || upper.contains("코스닥")
        let targetId = isKosdaq ? "KOSDAQ" : "KOSPI"
        let label = isKosdaq ? "코스닥" : "코스피"
        
        let eval = evaluateMarketRegime(marketId: targetId, basketAverageSentiment: basketAverageSentiment)
        guard eval.isReady else {
            return (false, label, 0.0)
        }
        return (eval.phase == .strongBear, label, eval.changePercent)
    }
    
    func bindCredentialsProvider(_ provider: @escaping @MainActor () -> ApiCredentials) {
        self.credentialsProvider = provider
    }
    
    /// 공유 토큰 관리자(KiwoomAuthManager), 우선순위 유량 제한기(ApiRateLimiter) 및 시스템 로그 콜백을 바인딩하는 메서드
    func bindSharedKiwoomPipeline(
        authManager: AuthManagingProtocol?,
        rateLimiter: RateLimitingProtocol?,
        logCallback: ApiLogCallback?
    ) {
        self.sharedAuthManager = authManager
        self.sharedRateLimiter = rateLimiter
        self.apiLogCallback = logCallback
        self.fetchedDomesticClosedCacheDate = nil
    }
    
    func startAutoRefresh() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshAllIndices(forceDomestic: false)
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }
    
    func stopAutoRefresh() {
        pollingTask?.cancel()
        pollingTask = nil
    }
    func refreshAllIndices(forceDomestic: Bool = true) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        
        let now = Date()
        let todayKST = currentKSTDateString(for: now)
        let isDomesticClosedNow = isKoreanMarketClosedNow(now)
        
        let domesticDefs: [(id: String, name: String, sectorCode: String, cnbcSym: String)] = [
            ("KOSPI", "코스피 (KOSPI)", "001", ".KS11"),
            ("KOSDAQ", "코스닥 (KOSDAQ)", "101", ".KQ11"),
            ("KPI200", "코스피 200", "201", ".KS200")
        ]
        
        let usDefs: [(id: String, name: String, region: String, cnbcSyms: [String], stooqSym: String)] = [
            ("NQ_FUT", "나스닥 100 선물", "US Futures", ["@ND.1", "NQ.1"], "nq.f"),
            ("IXIC", "나스닥 종합", "US Market", [".IXIC"], "^ndq"),
            ("SOX", "필라델피아 반도체", "US Semi", ["SOX.X", ".SOX"], "^sox")
        ]
        
        let creds = credentialsProvider?()
        var nextList: [MarketIndexQuote] = []
        let skipClosedPolling = !forceDomestic && isDomesticClosedNow && (fetchedDomesticClosedCacheDate == todayKST)
        var fetchedAnyDomestic = false
        
        for item in domesticDefs {
            if let lastWsTime = lastWebSocketSectorTickTime[item.id],
               now.timeIntervalSince(lastWsTime) < 15.0,
               let current = indices.first(where: { $0.id == item.id }),
               current.price > 0 {
                nextList.append(current)
                continue
            }
            
            if skipClosedPolling,
               let current = indices.first(where: { $0.id == item.id }),
               current.price > 0 {
                nextList.append(current)
                continue
            }
            
            if let prev = indices.first(where: { $0.id == item.id }), prev.price > 0 {
                previousPriceMap[item.id] = prev.price
            }
            
            if let kiwoomQuote = await fetchDomesticIndexFromKiwoom(
                id: item.id,
                name: item.name,
                sectorCode: item.sectorCode,
                credentials: creds
            ) {
                nextList.append(kiwoomQuote)
                fetchedAnyDomestic = true
            } else if let cnbcQuote = await fetchFromCNBC(
                id: item.id,
                name: item.name,
                region: "KRX",
                symbols: [item.cnbcSym]
            ) {
                nextList.append(cnbcQuote)
                fetchedAnyDomestic = true
            } else if let prev = indices.first(where: { $0.id == item.id }) {
                nextList.append(prev)
            }
        }
        
        if isDomesticClosedNow && fetchedAnyDomestic {
            fetchedDomesticClosedCacheDate = todayKST
        } else if !isDomesticClosedNow {
            fetchedDomesticClosedCacheDate = nil
        }
        
        for item in usDefs {
            if let prev = indices.first(where: { $0.id == item.id }), prev.price > 0 {
                previousPriceMap[item.id] = prev.price
            }
            if let cnbcQuote = await fetchFromCNBC(
                id: item.id,
                name: item.name,
                region: item.region,
                symbols: item.cnbcSyms
            ) {
                nextList.append(cnbcQuote)
            } else if let stooqQuote = await fetchFromStooqWithAccurateDiff(
                id: item.id,
                name: item.name,
                region: item.region,
                symbol: item.stooqSym
            ) {
                nextList.append(stooqQuote)
            } else if let prev = indices.first(where: { $0.id == item.id }) {
                nextList.append(prev)
            }
        }
        
        if !nextList.isEmpty {
            self.indices = nextList
            self.lastUpdated = Date()
        }
    }
    
    /// 현재 KST 기준 주말·공휴일 휴장일이거나 장 운영 외 시간(07:55 이전 또는 15:35 이후)인지 판별하는 헬퍼 메서드
    private func isKoreanMarketClosedNow(_ date: Date) -> Bool {
        if KRXMarketHolidayCalendar.holidayDescription(for: date) != nil {
            return true
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = seoulTimeZone
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        return minutes < (7 * 60 + 55) || minutes > (15 * 60 + 35)
    }
    
    private func currentKSTDateString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = seoulTimeZone
        return formatter.string(from: date)
    }
    private func fetchDomesticIndexFromKiwoom(
        id: String,
        name: String,
        sectorCode: String,
        credentials: ApiCredentials?
    ) async -> MarketIndexQuote? {
        guard let creds = credentials, creds.isValid,
              let authManager = sharedAuthManager else {
            return nil
        }
        
        let baseURL = KiwoomConfig.baseURL(isMockTrading: creds.isMockTrading)
        guard let sectUrl = URL(string: baseURL + "/api/dostk/sect") else {
            return nil
        }
        
        if let limiter = sharedRateLimiter {
            try? await limiter.acquireSlot(priority: .backgroundQuery)
        }
        
        guard let token = try? await authManager.getValidToken(), !token.isEmpty else {
            return nil
        }
        
        var req = URLRequest(url: sectUrl)
        req.httpMethod = "POST"
        req.timeoutInterval = 6.0
        req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        req.setValue("ka20001", forHTTPHeaderField: "api-id")
        req.setValue("N", forHTTPHeaderField: "cont-yn")
        req.setValue("", forHTTPHeaderField: "next-key")
        
        let mrktTp = (sectorCode == "101") ? "1" : "0"
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "mrkt_tp": mrktTp,
            "inds_cd": sectorCode
        ])
        
        emitApiLogIfEnabled(
            symbol: id,
            message: "[REST 호출] POST \(sectUrl.absoluteString) | api-id:ka20001 | 지수:\(id)(inds_cd:\(sectorCode))",
            isError: false
        )
        
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let httpResp = resp as? HTTPURLResponse else {
            emitApiLogIfEnabled(
                symbol: id,
                message: "[REST 응답] \(sectUrl.absoluteString) | api-id:ka20001 (\(id)) 네트워크 응답 오류",
                isError: true
            )
            return nil
        }
        
        guard httpResp.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            emitApiLogIfEnabled(
                symbol: id,
                message: "[REST 응답] \(sectUrl.absoluteString) | HTTP:\(httpResp.statusCode), api-id:ka20001 (\(id)) 실패",
                isError: true
            )
            return nil
        }
        
        let rawPrice = parseDouble(json["cur_prc"] ?? json["inds_cur_prc"])
        let price = abs(rawPrice)
        guard price > 0 else {
            emitApiLogIfEnabled(
                symbol: id,
                message: "[REST 응답] \(sectUrl.absoluteString) | HTTP:\(httpResp.statusCode), 지수값 미수신(\(id))",
                isError: true
            )
            return nil
        }
        
        let change = parseDouble(json["pred_pre"] ?? json["cmpr_pric"])
        let changePercent = parseDouble(json["flu_rt"] ?? json["prdy_ctrt"])
        
        emitApiLogIfEnabled(
            symbol: id,
            message: String(format: "[REST 응답] %@ | HTTP:%d, %@:%.2f (%+.2f%%)", sectUrl.absoluteString, httpResp.statusCode, id, price, changePercent),
            isError: false
        )
        
        return MarketIndexQuote(
            id: id,
            name: name,
            regionLabel: "KRX",
            price: price,
            change: change,
            changePercent: changePercent,
            isMarketClosed: false
        )
    }
    
    private func emitApiLogIfEnabled(symbol: String, message: String, isError: Bool) {
        guard SystemSettingsStore.current.enableApiCallLogging else { return }
        apiLogCallback?(symbol, message, isError)
    }
    private func fetchFromCNBC(id: String, name: String, region: String, symbols: [String]) async -> MarketIndexQuote? {
        let hostName = "quote" + ".cnbc.com"
        for sym in symbols {
            var components = URLComponents()
            components.scheme = "https"
            components.host = hostName
            components.path = "/quote-html-webservice/restQuote/symbolType/symbol"
            components.queryItems = [
                URLQueryItem(name: "symbols", value: sym),
                URLQueryItem(name: "requestMethod", value: "itv"),
                URLQueryItem(name: "noform", value: "1"),
                URLQueryItem(name: "partnerId", value: "2"),
                URLQueryItem(name: "fund", value: "1"),
                URLQueryItem(name: "exthrs", value: "1"),
                URLQueryItem(name: "output", value: "json")
            ]
            guard let url = components.url else { continue }
            
            var req = URLRequest(url: url)
            req.timeoutInterval = 8.0
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
            
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard let httpResp = resp as? HTTPURLResponse, httpResp.statusCode == 200,
                      let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let formattedQuoteResult = root["FormattedQuoteResult"] as? [String: Any],
                      let quoteList = formattedQuoteResult["FormattedQuote"] as? [[String: Any]],
                      let first = quoteList.first else {
                    continue
                }
                
                let price = parseDouble(first["last"])
                guard price > 0 else { continue }
                
                let change = parseDouble(first["change"])
                let changePercent = parseDouble(first["change_pct"])
                
                return MarketIndexQuote(
                    id: id,
                    name: name,
                    regionLabel: region,
                    price: price,
                    change: change,
                    changePercent: changePercent,
                    isMarketClosed: false
                )
            } catch {
                continue
            }
        }
        return nil
    }
    
    private func fetchFromStooqWithAccurateDiff(id: String, name: String, region: String, symbol: String) async -> MarketIndexQuote? {
        let hostName = "stooq" + ".com"
        var components = URLComponents()
        components.scheme = "https"
        components.host = hostName
        components.path = "/q/l/"
        components.queryItems = [
            URLQueryItem(name: "s", value: symbol),
            URLQueryItem(name: "f", value: "sd2t2ohlcp"),
            URLQueryItem(name: "h", value: ""),
            URLQueryItem(name: "e", value: "csv")
        ]
        guard let url = components.url else { return nil }
        
        var req = URLRequest(url: url)
        req.timeoutInterval = 8.0
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
        
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let httpResp = resp as? HTTPURLResponse, httpResp.statusCode == 200,
                  let text = String(data: data, encoding: .utf8) else {
                return nil
            }
            
            let lines = text
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard lines.count >= 2 else { return nil }
            
            let cols = lines[1].components(separatedBy: ",")
            guard cols.count >= 7, let closePrice = Double(cols[6]), closePrice > 0 else {
                return nil
            }
            
            var prevClose = (cols.count >= 8 ? Double(cols[7]) : nil) ?? 0.0
            if prevClose <= 0 || abs(prevClose - closePrice) < 0.0001 {
                if let histPrev = await fetchPreviousCloseFromStooqHistory(symbol: symbol, latestClose: closePrice) {
                    prevClose = histPrev
                } else {
                    prevClose = closePrice
                }
            }
            
            let change = closePrice - prevClose
            let changePercent = prevClose > 0 ? ((change / prevClose) * 100.0) : 0.0
            
            return MarketIndexQuote(
                id: id,
                name: name,
                regionLabel: region,
                price: closePrice,
                change: change,
                changePercent: changePercent,
                isMarketClosed: false
            )
        } catch {
            return nil
        }
    }
    
    private func fetchPreviousCloseFromStooqHistory(symbol: String, latestClose: Double) async -> Double? {
        let hostName = "stooq" + ".com"
        var components = URLComponents()
        components.scheme = "https"
        components.host = hostName
        components.path = "/q/d/l/"
        components.queryItems = [
            URLQueryItem(name: "s", value: symbol),
            URLQueryItem(name: "i", value: "d")
        ]
        guard let url = components.url else { return nil }
        
        var req = URLRequest(url: url)
        req.timeoutInterval = 8.0
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
        
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let httpResp = resp as? HTTPURLResponse, httpResp.statusCode == 200,
              let csvText = String(data: data, encoding: .utf8) else {
            return nil
        }
        
        let dataLines = csvText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("Date") }
        
        guard dataLines.count >= 2 else { return nil }
        let lastCols = dataLines[dataLines.count - 1].components(separatedBy: ",")
        let prevCols = dataLines[dataLines.count - 2].components(separatedBy: ",")
        
        if lastCols.count >= 5, prevCols.count >= 5,
           let lastBarClose = Double(lastCols[4]),
           let prevBarClose = Double(prevCols[4]),
           prevBarClose > 0 {
            if abs(lastBarClose - latestClose) < 1.0 {
                return prevBarClose
            }
            return lastBarClose
        }
        return nil
    }
    
    private func parseDouble(_ raw: Any?) -> Double {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let s = raw as? String {
            let cleaned = s
                .replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: "%", with: "")
                .replacingOccurrences(of: "+", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return Double(cleaned) ?? 0.0
        }
        return 0.0
    }
}
