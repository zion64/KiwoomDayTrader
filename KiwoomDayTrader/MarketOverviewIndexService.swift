// ============================================================================
// 파일명: MarketOverviewIndexService.swift
// 생성일시: 2026-12-26 02:45:00
// 설명: 국내 3대 지수(키움 공식 API) 및 미국·필라델피아 반도체 3대 지수(CNBC SOX.X + Stooq 2일 종가 비교 보정) 모듈
// ============================================================================

import Foundation
import Combine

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

/// 6대 국내·해외 주요 지수(코스피, 코스닥, 코스피200, 나스닥 선물, 나스닥, 필라델피아 반도체) 조회 및 주기적 갱신 클래스
@MainActor
final class MarketOverviewIndexService: ObservableObject {
    @Published private(set) var indices: [MarketIndexQuote] = []
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var isLoading: Bool = false
    
    private var pollingTask: Task<Void, Never>?
    private var credentialsProvider: (@MainActor () -> ApiCredentials)?
    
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
    
    func bindCredentialsProvider(_ provider: @escaping @MainActor () -> ApiCredentials) {
        self.credentialsProvider = provider
    }
    
    func startAutoRefresh() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshAllIndices()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }
    
    func stopAutoRefresh() {
        pollingTask?.cancel()
        pollingTask = nil
    }
    
    func refreshAllIndices() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        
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
        
        for item in domesticDefs {
            if let kiwoomQuote = await fetchDomesticIndexFromKiwoom(
                id: item.id,
                name: item.name,
                sectorCode: item.sectorCode,
                credentials: creds
            ) {
                nextList.append(kiwoomQuote)
            } else if let cnbcQuote = await fetchFromCNBC(
                id: item.id,
                name: item.name,
                region: "KRX",
                symbols: [item.cnbcSym]
            ) {
                nextList.append(cnbcQuote)
            } else if let prev = indices.first(where: { $0.id == item.id }) {
                nextList.append(prev)
            }
        }
        
        for item in usDefs {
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
    
    private func fetchDomesticIndexFromKiwoom(
        id: String,
        name: String,
        sectorCode: String,
        credentials: ApiCredentials?
    ) async -> MarketIndexQuote? {
        guard let creds = credentials, creds.isValid else { return nil }
        
        let baseURL = KiwoomConfig.baseURL(isMockTrading: creds.isMockTrading)
        guard let tokenUrl = URL(string: baseURL + KiwoomConfig.tokenEndpoint),
              let sectUrl = URL(string: baseURL + "/api/dostk/sect") else {
            return nil
        }
        
        var tokenReq = URLRequest(url: tokenUrl)
        tokenReq.httpMethod = "POST"
        tokenReq.timeoutInterval = 6.0
        tokenReq.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        tokenReq.httpBody = try? JSONSerialization.data(withJSONObject: [
            "grant_type": "client_credentials",
            "appkey": creds.appKey,
            "secretkey": creds.appSecret
        ])
        
        guard let (tData, tResp) = try? await URLSession.shared.data(for: tokenReq),
              let tHttp = tResp as? HTTPURLResponse, tHttp.statusCode == 200,
              let tJson = try? JSONSerialization.jsonObject(with: tData) as? [String: Any],
              let token = (tJson["token"] as? String) ?? (tJson["access_token"] as? String),
              !token.isEmpty else {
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
        
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let httpResp = resp as? HTTPURLResponse, httpResp.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        
        let rawPrice = parseDouble(json["cur_prc"] ?? json["inds_cur_prc"])
        let price = abs(rawPrice)
        guard price > 0 else { return nil }
        
        let change = parseDouble(json["pred_pre"] ?? json["cmpr_pric"])
        let changePercent = parseDouble(json["flu_rt"] ?? json["prdy_ctrt"])
        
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
    
    /// Stooq 실시간 시세(/q/l/) 및 일봉 히스토리(/q/d/l/)의 직전 거래일 종가를 결합해 정확한 전일 대비 등락을 산출하는 메서드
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
    
    /// Stooq 일봉 히스토리 CSV에서 직전 거래일 종가를 추출하는 보조 메서드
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
            // 히스토리 마지막 행이 이미 당일 종가라면 그 앞 행(prevBarClose)이 전일 종가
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
