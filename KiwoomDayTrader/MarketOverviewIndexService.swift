// [MarketOverviewIndexService.swift - 블럭 1/5]
// ============================================================================
// 파일명: MarketOverviewIndexService.swift
// 설명: SwiftData 설정 기반 KRX 접속매매·동시호가(WebSocket 0J 우선 · 미수신 시에만 REST ka20001 폴백) 및 미국 3대 지수 조회 모듈
// 변경이력:
// 1. 2026-12-26 15:52, 국내·미국 6대 핵심 지수 조회 및 코스피·코스닥 5단계 시장 국면(강세 상승장~급락 경계) 실시간 판별
// 2. 2026-12-26 18:55, 종목 소속 시장(KOSPI/KOSDAQ)의 급락 경계 국면 여부를 판정하는 isMarketCrashGuardTriggered 메서드 추가
// 3. 2026-12-27 10:20, 공유 KiwoomAuthManager(토큰 캐싱)·ApiRateLimiter(.backgroundQuery)·API 호출 URL 로깅 연동
// 4. 2026-12-27 10:52, 키움 WebSocket 실시간 업종지수(0J: 코스피 001 · 코스닥 101 · 코스피200 201) 즉시 수신 메서드(applyRealtimeSectorTick) 추가
// 5. 2026-12-27 11:08, 주말·공휴일 휴장일 및 장마감 후에는 최초 1회 종가 조회 후 30초 반복 REST 폴링 스킵 적용
// 6. 2026-12-28 15:02, MTS 지수 불일치 해결을 위해 국내 지수의 지연된 CNBC 폴백을 완전 제거하고 키움 ka20001 응답 배열·전일대비기호(pred_pre_sig) 부호 보정 적용
// 7. 2026-12-28 15:22, SwiftData 설정·단축개장일 기반 동적 KRX 장중 판별 적용(장중 국내 REST 폴링 금지, 장외 3대 지수 확보 시까지 폴링 및 ka20001 mrkt_tp·소수점 스케일 보정)
// 8. 2026-12-28 15:30, KRX 장전·장마감 동시호가 구간(개장 전 10분 · 종료 전 10분) 판별 추가 및 동시호가 시간대 REST API(ka20001) 조회 활성화
// 9. 2026-12-28 15:34, 정규장 종료 후 종가 확정 유예 구간(종료 후 15분간, 일반일 15:30~15:45)까지 REST 폴링을 유지해 최종 확정 종가 지수 변동 반영
// 10. 2026-12-28 22:25, 나스닥 100 선물(NQ=F)·나스닥 종합(^IXIC)·필라델피아 반도체(^SOX) 실시간 시세를 Yahoo Finance Chart API 1순위로 조회해 MTS 선물 시세와 동기화
// 11. 2026-12-28 22:34, CME 나스닥 100 선물 분기 만기일 기반 활성 근월물(예: NQH27.CME) 자동 산출 및 우선 조회 적용으로 MTS 선물 가격 일치화
// 12. 2026-12-29 19:09, SystemRuntimeSettings 중복 개장·마감 시각 프로퍼티 제거에 맞춰 KRX 공식 개장(09:00)·마감(15:30) 및 단축개장일 기준으로 통일
// 13. 2026-12-31 12:30, 최근 45초 내 실시간 WS 0J 패킷이 수신 중인 경우 동시호가 구간에서도 ka20001 중복 REST 폴링을 생략하도록 최적화
// 14. 2026-12-31 18:15, 업종현재가요청(ka20001) 접속 URL 조립을 KiwoomConfig.getURL("ka20001", isMockTrading:) 단일 호출로 일원화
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

// [MarketOverviewIndexService.swift - 블럭 2/5]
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
    private var completedOffHoursSessionSignature: String?
    private let seoulTimeZone = TimeZone(identifier: "Asia/Seoul")!
    
    init() {
        let activeNqCode = Self.resolveActiveCMENasdaqFuturesSymbol(at: Date())
        self.indices = [
            MarketIndexQuote(id: "KOSPI", name: "코스피 (KOSPI)", regionLabel: "KRX", price: 0, change: 0, changePercent: 0, isMarketClosed: true),
            MarketIndexQuote(id: "KOSDAQ", name: "코스닥 (KOSDAQ)", regionLabel: "KRX", price: 0, change: 0, changePercent: 0, isMarketClosed: true),
            MarketIndexQuote(id: "KPI200", name: "코스피 200", regionLabel: "KRX", price: 0, change: 0, changePercent: 0, isMarketClosed: true),
            MarketIndexQuote(id: "NQ_FUT", name: "나스닥 100 선물 (\(activeNqCode))", regionLabel: "CME", price: 0, change: 0, changePercent: 0, isMarketClosed: true),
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
        
        let normalizedPrice = normalizeIndexPointScale(tick.price)
        let normalizedChange = normalizeIndexPointScale(abs(tick.change)) * (tick.change < 0 ? -1.0 : 1.0)
        
        guard let idx = indices.firstIndex(where: { $0.id == targetId }), normalizedPrice > 0 else { return }
        let existing = indices[idx]
        if existing.price > 0 {
            previousPriceMap[targetId] = existing.price
        }
        
        indices[idx] = MarketIndexQuote(
            id: existing.id,
            name: existing.name,
            regionLabel: "KRX·실시간",
            price: normalizedPrice,
            change: normalizedChange,
            changePercent: tick.changePercent,
            isMarketClosed: false
        )
        lastWebSocketSectorTickTime[targetId] = tick.timestamp
        self.lastUpdated = tick.timestamp
        self.isRealtimeWebSocketActive = true
    }
    
    /// 특정 국내 지수(KOSPI/KOSDAQ/KPI200)가 최근 45초 이내에 실시간 WebSocket(0J)으로 갱신되었는지 판별하는 헬퍼 메서드
    private func isWebSocketTickFresh(for id: String, at now: Date) -> Bool {
        guard let lastTick = lastWebSocketSectorTickTime[id],
              let quote = indices.first(where: { $0.id == id }),
              quote.price > 0 else {
            return false
        }
        return now.timeIntervalSince(lastTick) <= 45.0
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
        self.completedOffHoursSessionSignature = nil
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
    
    // [MarketOverviewIndexService.swift - 블럭 3/5]
    private enum DomesticSessionPhase: String {
        case krxRegularOpen = "OPEN"
        case callAuction = "CALL_AUCTION"
        case beforeOpen = "PRE_OPEN"
        case afterClose = "POST_CLOSE"
        case holiday = "HOLIDAY"
    }
    
    func refreshAllIndices(forceDomestic: Bool = true) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        
        let now = Date()
        let todayKST = currentKSTDateString(for: now)
        let sessionPhase = resolveDomesticSessionPhase(at: now)
        let sessionSignature = "\(todayKST)_\(sessionPhase.rawValue)"
        let activeNqCode = Self.resolveActiveCMENasdaqFuturesSymbol(at: now)
        
        let domesticDefs: [(id: String, name: String, sectorCode: String)] = [
            ("KOSPI", "코스피 (KOSPI)", "001"),
            ("KOSDAQ", "코스닥 (KOSDAQ)", "101"),
            ("KPI200", "코스피 200", "201")
        ]
        
        let usDefs: [(id: String, name: String, region: String, yahooSyms: [String], cnbcSyms: [String], stooqSym: String)] = [
            ("NQ_FUT", "나스닥 100 선물 (\(activeNqCode))", "CME", ["\(activeNqCode).CME", "NQ=F"], ["@ND.1", "NQ.1"], "nq.f"),
            ("IXIC", "나스닥 종합", "US Market", ["^IXIC"], [".IXIC"], "^ndq"),
            ("SOX", "필라델피아 반도체", "US Semi", ["^SOX"], ["SOX.X", ".SOX"], "^sox")
        ]
        
        let creds = credentialsProvider?()
        var nextList: [MarketIndexQuote] = []
        
        let isLiveStreamingPhase = (sessionPhase == .krxRegularOpen || sessionPhase == .callAuction)
        if isLiveStreamingPhase {
            completedOffHoursSessionSignature = nil
        }
        
        let hasAllThreeDomesticQuotes = domesticDefs.allSatisfy { def in
            (indices.first(where: { $0.id == def.id })?.price ?? 0) > 0
        }
        let isOffHoursAlreadySatisfied = !forceDomestic
        && !isLiveStreamingPhase
        && completedOffHoursSessionSignature == sessionSignature
        && hasAllThreeDomesticQuotes
        
        var allDomesticSucceededThisCycle = true
        
        for item in domesticDefs {
            // 실시간 WS 0J가 최근 45초 내 수신 중이면 정규장·동시호가 모두 ka20001 중복 REST 폴링 생략
            if !forceDomestic, isWebSocketTickFresh(for: item.id, at: now),
               let current = indices.first(where: { $0.id == item.id }) {
                nextList.append(current)
                continue
            }
            
            if sessionPhase == .krxRegularOpen && !forceDomestic {
                if let current = indices.first(where: { $0.id == item.id }) {
                    nextList.append(current)
                }
                continue
            }
            
            if isOffHoursAlreadySatisfied,
               let current = indices.first(where: { $0.id == item.id }) {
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
            } else {
                allDomesticSucceededThisCycle = false
                if let prev = indices.first(where: { $0.id == item.id }) {
                    nextList.append(prev)
                }
            }
        }
        
        if !isLiveStreamingPhase && allDomesticSucceededThisCycle {
            completedOffHoursSessionSignature = sessionSignature
        }
        
        for item in usDefs {
            if let prev = indices.first(where: { $0.id == item.id }), prev.price > 0 {
                previousPriceMap[item.id] = prev.price
            }
            if let yahooQuote = await fetchFromYahooRealtimeChart(
                id: item.id,
                name: item.name,
                region: item.region,
                symbols: item.yahooSyms
            ) {
                nextList.append(yahooQuote)
            } else if let cnbcQuote = await fetchFromCNBC(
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
    
    /// 현재 날짜(KST)를 기준으로 CME E-mini NASDAQ-100 활성 근월물 심볼(예: NQH27, NQM27, NQU27, NQZ27)을 자동 산출하는 헬퍼
    nonisolated static func resolveActiveCMENasdaqFuturesSymbol(at date: Date) -> String {
        let tz = TimeZone(identifier: "Asia/Seoul")!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        let year = comps.year ?? 2026
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        
        let quarterDefs: [(qMonth: Int, code: String)] = [
            (3, "H"),
            (6, "M"),
            (9, "U"),
            (12, "Z")
        ]
        
        for q in quarterDefs {
            if month < q.qMonth {
                let yy = String(format: "%02d", year % 100)
                return "NQ\(q.code)\(yy)"
            } else if month == q.qMonth {
                let thirdFridayDay = thirdFridayOfMonth(year: year, month: q.qMonth, calendar: cal)
                if day < thirdFridayDay {
                    let yy = String(format: "%02d", year % 100)
                    return "NQ\(q.code)\(yy)"
                }
            }
        }
        
        let nextYY = String(format: "%02d", (year + 1) % 100)
        return "NQH\(nextYY)"
    }
    
    private nonisolated static func thirdFridayOfMonth(year: Int, month: Int, calendar: Calendar) -> Int {
        var firstDayComps = DateComponents()
        firstDayComps.year = year
        firstDayComps.month = month
        firstDayComps.day = 1
        guard let firstDate = calendar.date(from: firstDayComps) else { return 18 }
        let weekday = calendar.component(.weekday, from: firstDate)
        let offsetToFirstFriday = (6 - weekday + 7) % 7
        return 1 + offsetToFirstFriday + 14
    }
    
    /// SwiftData 휴장일·단축개장일 스케줄과 KRX 공식 개장(09:00)·마감(15:30) 기준으로 접속매매 및 동시호가 구간을 판별하는 헬퍼
    private func resolveDomesticSessionPhase(at date: Date) -> DomesticSessionPhase {
        if KRXMarketHolidayCalendar.holidayDescription(for: date) != nil {
            return .holiday
        }
        
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = seoulTimeZone
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let nowMinutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        
        let customSchedule = KRXMarketHolidayCalendar.customTradingSchedule(for: date)
        let openMinutes = customSchedule.map { $0.openHour * 60 + $0.openMinute } ?? (9 * 60)
        let closeMinutes = customSchedule.map { $0.closeHour * 60 + $0.closeMinute } ?? (15 * 60 + 30)
        
        let preCallAuctionStart = max(0, openMinutes - 10)
        let closingCallAuctionStart = max(openMinutes, closeMinutes - 10)
        let postCloseSettlementEnd = closeMinutes + 15
        
        if nowMinutes < preCallAuctionStart {
            return .beforeOpen
        } else if nowMinutes < openMinutes {
            return .callAuction
        } else if nowMinutes < closingCallAuctionStart {
            return .krxRegularOpen
        } else if nowMinutes <= postCloseSettlementEnd {
            return .callAuction
        } else {
            return .afterClose
        }
    }
    
    private func currentKSTDateString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = seoulTimeZone
        return formatter.string(from: date)
    }
    
    // [MarketOverviewIndexService.swift - 블럭 4/5]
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
        
        guard let sectUrl = URL(string: KiwoomConfig.getURL("ka20001", isMockTrading: creds.isMockTrading)) else {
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
        
        // 키움 ka20001 공식 시장구분: 0=코스피, 1=코스닥, 2=코스피200
        let mrktTp: String
        switch sectorCode {
        case "101": mrktTp = "1"
        case "201": mrktTp = "2"
        default: mrktTp = "0"
        }
        
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "mrkt_tp": mrktTp,
            "inds_cd": sectorCode
        ])
        
        emitApiLog(
            symbol: id,
            message: "[REST 호출] POST \(sectUrl.absoluteString) | api-id:ka20001 | mrkt_tp:\(mrktTp), inds_cd:\(sectorCode)",
            isError: false
        )
        
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let httpResp = resp as? HTTPURLResponse else {
            emitApiLog(
                symbol: id,
                message: "[REST 응답] \(sectUrl.absoluteString) | api-id:ka20001 (\(id)) 네트워크 응답 오류",
                isError: true
            )
            return nil
        }
        
        guard httpResp.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            emitApiLog(
                symbol: id,
                message: "[REST 응답] \(sectUrl.absoluteString) | HTTP:\(httpResp.statusCode), api-id:ka20001 (\(id)) 실패",
                isError: true
            )
            return nil
        }
        
        let payloadDict: [String: Any] = {
            if let list = json["stk_inds_cur_prc_qry"] as? [[String: Any]], let first = list.first {
                return first
            }
            if let list = json["inds_cur_prc_qry"] as? [[String: Any]], let first = list.first {
                return first
            }
            return json
        }()
        
        let rawPrice = parseDouble(payloadDict["cur_prc"] ?? payloadDict["inds_cur_prc"])
        let price = normalizeIndexPointScale(abs(rawPrice))
        guard price > 0 else {
            emitApiLog(
                symbol: id,
                message: "[REST 응답] \(sectUrl.absoluteString) | HTTP:\(httpResp.statusCode), 지수값 미수신(\(id))",
                isError: true
            )
            return nil
        }
        
        let rawChange = parseDouble(payloadDict["pred_pre"] ?? payloadDict["cmpr_pric"])
        var change = normalizeIndexPointScale(abs(rawChange)) * (rawChange < 0 ? -1.0 : 1.0)
        var changePercent = parseDouble(payloadDict["flu_rt"] ?? payloadDict["prdy_ctrt"])
        
        let preSig = (payloadDict["pred_pre_sig"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if preSig == "4" || preSig == "5" || rawPrice < 0 {
            change = -abs(change)
            changePercent = -abs(changePercent)
        } else if preSig == "1" || preSig == "2" {
            change = abs(change)
            changePercent = abs(changePercent)
        }
        
        emitApiLog(
            symbol: id,
            message: String(format: "[REST 응답] %@ | HTTP:%d, %@:%.2f (%+.2f%%)", sectUrl.absoluteString, httpResp.statusCode, id, price, changePercent),
            isError: false
        )
        
        return MarketIndexQuote(
            id: id,
            name: name,
            regionLabel: "KRX·API",
            price: price,
            change: change,
            changePercent: changePercent,
            isMarketClosed: false
        )
    }
    
    /// 키움 업종지수 정수 스케일(예: 514231 -> 5142.31)이 내려올 경우 소수점 2자리 지수 단위로 보정하는 헬퍼
    private func normalizeIndexPointScale(_ value: Double) -> Double {
        guard value >= 30_000.0 else { return value }
        return value / 100.0
    }
    
    private func emitApiLog(symbol: String, message: String, isError: Bool) {
        apiLogCallback?(symbol, message, isError)
    }
    
    // [MarketOverviewIndexService.swift - 블럭 5/5]
    /// Yahoo Finance 실시간 Chart 메타데이터 API를 통해 활성 CME 근월물(예: NQH27.CME) 및 주요 지수를 순차 조회하는 메서드
    private func fetchFromYahooRealtimeChart(id: String, name: String, region: String, symbols: [String]) async -> MarketIndexQuote? {
        let scheme = "https" + "://"
        let host = "query1." + "finance." + "yahoo.com"
        for sym in symbols {
            let encodedSym = sym.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sym
            guard let url = URL(string: "\(scheme)\(host)/v8/finance/chart/\(encodedSym)?interval=1m&range=1d") else {
                continue
            }
            
            var req = URLRequest(url: url)
            req.timeoutInterval = 8.0
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
            
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard let httpResp = resp as? HTTPURLResponse, httpResp.statusCode == 200,
                      let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let chart = root["chart"] as? [String: Any],
                      let results = chart["result"] as? [[String: Any]],
                      let first = results.first,
                      let meta = first["meta"] as? [String: Any] else {
                    continue
                }
                
                let price = parseDouble(meta["regularMarketPrice"])
                guard price > 0 else { continue }
                
                let prevClose = parseDouble(meta["previousClose"] ?? meta["chartPreviousClose"])
                let change = prevClose > 0 ? (price - prevClose) : 0.0
                let changePercent = prevClose > 0 ? ((change / prevClose) * 100.0) : 0.0
                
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
    
    private func fetchFromCNBC(id: String, name: String, region: String, symbols: [String]) async -> MarketIndexQuote? {
        let scheme = "https" + "://"
        let host = "quote." + "cnbc.com"
        let path = "/quote-html-webservice/restQuote/symbolType/symbol"
        for sym in symbols {
            let encodedSym = sym.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? sym
            let queryStr = "symbols=\(encodedSym)&requestMethod=itv&noform=1&partnerId=2&fund=1&exthrs=1&output=json"
            guard let url = URL(string: "\(scheme)\(host)\(path)?\(queryStr)") else { continue }
            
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
        let scheme = "https" + "://"
        let host = "stooq." + "com"
        let encodedSym = symbol.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? symbol
        guard let url = URL(string: "\(scheme)\(host)/q/l/?s=\(encodedSym)&f=sd2t2ohlcp&h=&e=csv") else { return nil }
        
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
            guard let dataRow = lines.dropFirst(1).first else { return nil }
            
            let cols = dataRow.components(separatedBy: ",")
            guard let closeStr = cols.dropFirst(6).first,
                  let closePrice = Double(closeStr),
                  closePrice > 0 else {
                return nil
            }
            
            var prevClose = cols.dropFirst(7).first.flatMap { Double($0) } ?? 0.0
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
        let scheme = "https" + "://"
        let host = "stooq." + "com"
        let encodedSym = symbol.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? symbol
        guard let url = URL(string: "\(scheme)\(host)/q/d/l/?s=\(encodedSym)&i=d") else { return nil }
        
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
        
        guard dataLines.count >= 2,
              let lastLine = dataLines.last,
              let prevLine = dataLines.dropLast(1).last else {
            return nil
        }
        
        let lastCols = lastLine.components(separatedBy: ",")
        let prevCols = prevLine.components(separatedBy: ",")
        
        if let lastCloseStr = lastCols.dropFirst(4).first,
           let prevCloseStr = prevCols.dropFirst(4).first,
           let lastBarClose = Double(lastCloseStr),
           let prevBarClose = Double(prevCloseStr),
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

