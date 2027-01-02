//
//  KiwoomDayTraderTests.swift
//  KiwoomDayTraderTests
//
//  Created by 안종덕 on 12/25/26.
//

import Foundation
import Testing
@testable import KiwoomDayTrader

private final class APISpecMockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var specData = Data()
    private static var apiStatusCode = 200
    private static var specStatusCode = 200
    private static var failAPIRequest = false
    private(set) static var requestCount = 0

    static func configure(
        specData: Data,
        apiStatusCode: Int = 200,
        specStatusCode: Int = 200,
        failAPIRequest: Bool = false
    ) {
        lock.lock()
        self.specData = specData
        self.apiStatusCode = apiStatusCode
        self.specStatusCode = specStatusCode
        self.failAPIRequest = failAPIRequest
        self.requestCount = 0
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.requestCount += 1
        let requestCount = Self.requestCount
        let failAPIRequest = Self.failAPIRequest
        let statusCode = requestCount == 1 ? Self.apiStatusCode : Self.specStatusCode
        let data = Self.specData
        Self.lock.unlock()

        if requestCount == 1, failAPIRequest {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }

        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: nil
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: requestCount == 1
            ? Data("[{\"sha\":\"\(String(repeating: "a", count: 40))\"}]".utf8)
            : data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite(.serialized)
struct KiwoomDayTraderTests {

    @Test func example() async throws {
        // Write your test here and use APIs like `#expect(...)` to check expected conditions.
        // Swift Testing Documentation
        // https://developer.apple.com/documentation/testing
    }

    // 작성자: Copilot (AI assistant)
    // 작성일시: 2026-12-29 20:50 KST
    // 변경 사유: 정상 종료 감지와 이전 세대 종료 신호 무시 동작을 검증
    @Test func streamConsumerCompletionIsDetected() {
        var tracker = StreamConsumerCompletionTracker()
        let generation = tracker.beginGeneration()

        #expect(!tracker.hasCompletedConsumer)
        tracker.markCompleted(.sessionNotices, generation: generation)
        #expect(tracker.hasCompletedConsumer)
    }

    @Test func staleStreamConsumerCompletionIsIgnored() {
        var tracker = StreamConsumerCompletionTracker()
        let staleGeneration = tracker.beginGeneration()
        _ = tracker.beginGeneration()

        tracker.markCompleted(.referenceInfo, generation: staleGeneration)

        #expect(!tracker.hasCompletedConsumer)
    }

    @Test @MainActor func apiSpecMetadataNameIsPersistedAndAppliedToLogs() throws {
        let json = """
        {
          "apis": {
            "호가요청(ka10004)": {
              "meta": {"API ID": "ka10004", "API 명": "호가요청", "Method": "POST", "URL": "/api/dostk/mrkcond"},
              "request": {
                "header": [{"element": "api-id", "depth": 0, "type": "String", "required": "Y", "length": "10", "한글명": "TR명", "is_section": false}],
                "body": [{"element": "stk_cd", "depth": 0, "type": "String", "required": "Y", "length": "20", "한글명": "종목코드", "is_section": false, "description": "excluded"}]
              },
              "response": {
                "header": [],
                "body": [{"element": "bid_req_base_tm", "depth": 0, "type": "String", "required": "N", "length": "20", "한글명": "호가잔량기준시간", "is_section": false}]
              }
            },
            "미사용API(ka19999)": {
              "meta": {"API ID": "ka19999", "API 명": "미사용", "Method": "GET", "URL": "/unused"},
              "request": {"header": [], "body": []},
              "response": {"header": [], "body": []}
            }
          }
        }
        """

        let fingerprints = try KiwoomAPISpecParser.parseFingerprints(from: Data(json.utf8))
        let fingerprint = try #require(fingerprints["ka10004"])

        #expect(fingerprints.count == 1)
        #expect(fingerprint.name == "호가요청")
        #expect(fingerprint.requestBody.first?.element == "stk_cd")
        #expect(fingerprint.requestBody.first?.required == "Y")
        #expect(fingerprint.responseBody.first?.element == "bid_req_base_tm")

        let suiteName = "KiwoomDayTraderTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(
            try JSONEncoder().encode(fingerprints),
            forKey: "kiwoom.apiSpecMonitor.snapshot"
        )

        _ = KiwoomAPISpecMonitor(defaults: defaults)
        let officialNames = KiwoomAPISpecMonitor.persistedAPINameMap(defaults: defaults)
        let logMessage = TradingJournalAndAuditService.addingTRNames(
            to: "[REST 호출] api-id:ka10004",
            apiNames: officialNames
        )

        #expect(officialNames["ka10004"] == "호가요청")
        #expect(logMessage == "[REST 호출] api-id:ka10004(호가요청)")
    }

    @Test func apiSpecFingerprintChangesWhenResponseFieldTypeChanges() throws {
        func fingerprint(responseType: String) throws -> KiwoomAPIContractFingerprint {
            let json = """
            {
              "apis": {
                "호가요청(ka10004)": {
                  "meta": {"API ID": "ka10004", "API 명": "호가요청", "Method": "POST", "URL": "/api/dostk/mrkcond"},
                  "request": {"header": [], "body": []},
                  "response": {
                    "header": [],
                    "body": [{"element": "bid_req_base_tm", "depth": 0, "type": "\(responseType)", "required": "N", "length": "20", "한글명": "호가잔량기준시간", "is_section": false}]
                  }
                }
              }
            }
            """
            return try #require(KiwoomAPISpecParser.parseFingerprints(from: Data(json.utf8))["ka10004"])
        }

        #expect(try fingerprint(responseType: "String") != fingerprint(responseType: "Number"))
    }

    @Test @MainActor func startupContractValidationAlwaysFetchesOnceAndStoresCurrentResult() async throws {
        let specURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Specs/kiwoom_api_spec.json")
        let specData = try Data(contentsOf: specURL)
        APISpecMockURLProtocol.configure(
            specData: specData,
            apiStatusCode: 200,
            specStatusCode: 200
        )
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [APISpecMockURLProtocol.self]
        let session = URLSession(configuration: configuration)

        let suiteName = "KiwoomDayTraderTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let savedSnapshot = try KiwoomAPISpecParser.parseFingerprints(from: specData)
        defaults.set(try JSONEncoder().encode(savedSnapshot), forKey: "kiwoom.apiSpecMonitor.snapshot")
        defaults.set(String(repeating: "a", count: 40), forKey: "kiwoom.apiSpecMonitor.lastSeenSHA")
        defaults.set(Date(), forKey: "kiwoom.apiSpecMonitor.lastAttempt")

        let monitor = KiwoomAPISpecMonitor(defaults: defaults, session: session)
        await monitor.checkIfNeeded()
        await monitor.checkIfNeeded()

        #expect(monitor.verificationState == .verified)
        #expect(monitor.verificationResults.count == KiwoomAPISpecParser.expectedTRCodes().count)
        #expect(monitor.verificationResults.contains { $0.contains("endpoint 출처 표기 차이") })
        #expect(APISpecMockURLProtocol.requestCount == 2)
        #expect(defaults.string(forKey: "kiwoom.apiSpecMonitor.verificationState") == "verified")
    }

    @Test @MainActor func startupContractMismatchIsFailedAndDoesNotReplaceBaseline() async throws {
        let specURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Specs/kiwoom_api_spec.json")
        let specData = try Data(contentsOf: specURL)
        var root = try #require(JSONSerialization.jsonObject(with: specData) as? [String: Any])
        var apis = try #require(root["apis"] as? [String: [String: Any]])
        let entry = try #require(apis.first { item in
            (item.value["meta"] as? [String: Any])?["API ID"] as? String == "ka10004"
        })
        var api = entry.value
        var request = try #require(api["request"] as? [String: Any])
        request["body"] = []
        api["request"] = request
        var response = try #require(api["response"] as? [String: Any])
        var responseFields = try #require(response["body"] as? [[String: Any]])
        responseFields[0]["type"] = "Number"
        response["body"] = responseFields
        api["response"] = response
        apis[entry.key] = api
        root["apis"] = apis
        let mismatchedSpec = try JSONSerialization.data(withJSONObject: root)

        APISpecMockURLProtocol.configure(
            specData: mismatchedSpec,
            apiStatusCode: 200,
            specStatusCode: 200
        )
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [APISpecMockURLProtocol.self]
        let session = URLSession(configuration: configuration)

        let suiteName = "KiwoomDayTraderTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let priorSnapshot = Data("prior snapshot".utf8)
        defaults.set(priorSnapshot, forKey: "kiwoom.apiSpecMonitor.snapshot")
        defaults.set("prior-sha", forKey: "kiwoom.apiSpecMonitor.lastSeenSHA")

        let monitor = KiwoomAPISpecMonitor(defaults: defaults, session: session)
        await monitor.checkIfNeeded()

        #expect(monitor.verificationState == .failed)
        #expect(monitor.verificationResults.contains { $0.contains("ka10004") && $0.contains("요청 불일치") })
        #expect(monitor.verificationResults.contains { $0.contains("ka10004") && $0.contains("응답 불일치") })
        #expect(defaults.data(forKey: "kiwoom.apiSpecMonitor.snapshot") == priorSnapshot)
        #expect(defaults.string(forKey: "kiwoom.apiSpecMonitor.lastSeenSHA") == "prior-sha")
    }

    @Test @MainActor func startupSpecFailureSkipsAndPreservesPreviousBaseline() async throws {
        APISpecMockURLProtocol.configure(
            specData: Data("not used".utf8),
            apiStatusCode: 200,
            specStatusCode: 404
        )
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [APISpecMockURLProtocol.self]
        let session = URLSession(configuration: configuration)

        let suiteName = "KiwoomDayTraderTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let priorSnapshot = Data("prior snapshot".utf8)
        defaults.set(priorSnapshot, forKey: "kiwoom.apiSpecMonitor.snapshot")
        defaults.set("prior-sha", forKey: "kiwoom.apiSpecMonitor.lastSeenSHA")
        defaults.set("verified", forKey: "kiwoom.apiSpecMonitor.verificationState")
        defaults.set("이전 검증 결과", forKey: "kiwoom.apiSpecMonitor.verificationStatus")

        let monitor = KiwoomAPISpecMonitor(defaults: defaults, session: session)
        #expect(monitor.verificationState == .verified)
        #expect(monitor.verificationStatus.contains("이전 실행 결과"))
        await monitor.checkIfNeeded()
        await monitor.checkIfNeeded()

        #expect(monitor.verificationState == .skipped)
        #expect(monitor.verificationStatus.contains("건너뜁니다"))
        #expect(!monitor.verificationStatus.contains("완료했습니다"))
        #expect(defaults.data(forKey: "kiwoom.apiSpecMonitor.snapshot") == priorSnapshot)
        #expect(defaults.string(forKey: "kiwoom.apiSpecMonitor.lastSeenSHA") == "prior-sha")
        #expect(APISpecMockURLProtocol.requestCount == 2)
    }

    @Test @MainActor func successfulRunReplacesCorruptedSavedBaseline() async throws {
        let specURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Specs/kiwoom_api_spec.json")
        let specData = try Data(contentsOf: specURL)
        APISpecMockURLProtocol.configure(
            specData: specData,
            apiStatusCode: 200,
            specStatusCode: 200
        )
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [APISpecMockURLProtocol.self]
        let session = URLSession(configuration: configuration)

        let suiteName = "KiwoomDayTraderTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(Data("corrupted snapshot".utf8), forKey: "kiwoom.apiSpecMonitor.snapshot")
        defaults.set("prior-sha", forKey: "kiwoom.apiSpecMonitor.lastSeenSHA")

        let monitor = KiwoomAPISpecMonitor(defaults: defaults, session: session)
        await monitor.checkIfNeeded()

        #expect(monitor.verificationState == .verified)
        #expect(try JSONDecoder().decode(
            [String: KiwoomAPIContractFingerprint].self,
            from: #require(defaults.data(forKey: "kiwoom.apiSpecMonitor.snapshot"))
        ).count == KiwoomAPISpecParser.expectedTRCodes().count)
        #expect(defaults.string(forKey: "kiwoom.apiSpecMonitor.lastSeenSHA") == String(repeating: "a", count: 40))
    }

    @Test @MainActor func startupGitHubConnectionFailureSkipsWithoutUsingStoredSnapshot() async throws {
        APISpecMockURLProtocol.configure(
            specData: Data(),
            failAPIRequest: true
        )
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [APISpecMockURLProtocol.self]
        let session = URLSession(configuration: configuration)

        let suiteName = "KiwoomDayTraderTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let priorSnapshot = Data("prior snapshot".utf8)
        defaults.set(priorSnapshot, forKey: "kiwoom.apiSpecMonitor.snapshot")
        defaults.set("prior-sha", forKey: "kiwoom.apiSpecMonitor.lastSeenSHA")

        let monitor = KiwoomAPISpecMonitor(defaults: defaults, session: session)
        await monitor.checkIfNeeded()

        #expect(monitor.verificationState == .skipped)
        #expect(monitor.verificationResults.isEmpty)
        #expect(defaults.data(forKey: "kiwoom.apiSpecMonitor.snapshot") == priorSnapshot)
        #expect(defaults.string(forKey: "kiwoom.apiSpecMonitor.lastSeenSHA") == "prior-sha")
        #expect(APISpecMockURLProtocol.requestCount == 1)
    }

    @Test @MainActor func malformedStartupSpecIsSkippedRatherThanAccepted() async throws {
        APISpecMockURLProtocol.configure(
            specData: Data("{".utf8),
            apiStatusCode: 200,
            specStatusCode: 200
        )
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [APISpecMockURLProtocol.self]
        let session = URLSession(configuration: configuration)

        let suiteName = "KiwoomDayTraderTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let priorSnapshot = Data("prior snapshot".utf8)
        defaults.set(priorSnapshot, forKey: "kiwoom.apiSpecMonitor.snapshot")
        defaults.set("prior-sha", forKey: "kiwoom.apiSpecMonitor.lastSeenSHA")

        let monitor = KiwoomAPISpecMonitor(defaults: defaults, session: session)
        await monitor.checkIfNeeded()

        #expect(monitor.verificationState == .skipped)
        #expect(monitor.verificationStatus.contains("건너뜁니다"))
        #expect(monitor.verificationResults.isEmpty)
        #expect(defaults.data(forKey: "kiwoom.apiSpecMonitor.snapshot") == priorSnapshot)
        #expect(defaults.string(forKey: "kiwoom.apiSpecMonitor.lastSeenSHA") == "prior-sha")
    }

    @Test @MainActor func malformedFieldMetadataSkipsStartupValidation() async throws {
        let specURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Specs/kiwoom_api_spec.json")
        let specData = try Data(contentsOf: specURL)
        var root = try #require(JSONSerialization.jsonObject(with: specData) as? [String: Any])
        var apis = try #require(root["apis"] as? [String: [String: Any]])
        let entry = try #require(apis.first { item in
            (item.value["meta"] as? [String: Any])?["API ID"] as? String == "ka10004"
        })
        var api = entry.value
        var response = try #require(api["response"] as? [String: Any])
        var responseFields = try #require(response["body"] as? [[String: Any]])
        responseFields[0].removeValue(forKey: "type")
        response["body"] = responseFields
        api["response"] = response
        apis[entry.key] = api
        root["apis"] = apis

        APISpecMockURLProtocol.configure(
            specData: try JSONSerialization.data(withJSONObject: root),
            apiStatusCode: 200,
            specStatusCode: 200
        )
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [APISpecMockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let suiteName = "KiwoomDayTraderTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let monitor = KiwoomAPISpecMonitor(defaults: defaults, session: session)
        await monitor.checkIfNeeded()

        #expect(monitor.verificationState == .skipped)
        #expect(monitor.verificationStatus.contains("건너뜁니다"))
    }

    @Test func accountSummaryParserMapsOfficialKt00004Fields() {
        let summary = KiwoomAccountClient.parseAccountSummary(from: [
            "entr": "125000",
            "tot_pur_amt": "100000",
            "tot_est_amt": "102500",
            "lspft": "2500",
            "lspft_rt": "2.5",
            "ord_alow_amt": "999999",
            "tot_evlt_amt": "888888",
            "tot_evlt_pl": "777777",
            "tot_prft_rt": "66.6"
        ])

        #expect(summary.depositAmount == 125_000)
        #expect(summary.totalPurchaseAmount == 100_000)
        #expect(summary.totalEvaluationAmount == 102_500)
        #expect(summary.totalProfitLossAmount == 2_500)
        #expect(summary.totalProfitLossRate == 2.5)
    }

    @Test func accountSummaryParserDefaultsMissingAndEmptyFieldsToZero() {
        let summary = KiwoomAccountClient.parseAccountSummary(from: [
            "entr": "",
            "tot_pur_amt": " ",
            "lspft_rt": ""
        ])

        #expect(summary.depositAmount == 0)
        #expect(summary.totalPurchaseAmount == 0)
        #expect(summary.totalEvaluationAmount == 0)
        #expect(summary.totalProfitLossAmount == 0)
        #expect(summary.totalProfitLossRate == 0)
        #expect(summary.holdings.isEmpty)
    }

    @Test func accountSummaryParserDoesNotUseKt00018OnlyFields() {
        let summary = KiwoomAccountClient.parseAccountSummary(from: [
            "ord_alow_amt": "999999",
            "tot_evlt_amt": "888888",
            "tot_evlt_pl": "777777",
            "tot_prft_rt": "66.6"
        ])

        #expect(summary.depositAmount == 0)
        #expect(summary.totalPurchaseAmount == 0)
        #expect(summary.totalEvaluationAmount == 0)
        #expect(summary.totalProfitLossAmount == 0)
        #expect(summary.totalProfitLossRate == 0)
    }

    @Test func realtimeOrderBookWindowExcludesConfiguredWeekdayHoliday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let weekdaySessionDate = calendar.date(
            from: DateComponents(year: 2027, month: 1, day: 4, hour: 10)
        )!

        #expect(KiwoomStockInfoClient.isWithinRealtimeOrderBookWindow(
            at: weekdaySessionDate,
            isHoliday: false
        ))
        #expect(!KiwoomStockInfoClient.isWithinRealtimeOrderBookWindow(
            at: weekdaySessionDate,
            isHoliday: true
        ))
    }

    @Test func orderBookStatusLabelDistinguishesMissingAndPartialLevels() {
        #expect(
            OrderBookDataStatus.label(hasAskLevels: false, hasBidLevels: false)
                == "호가 미수신 · 대체 가격 단계 표시"
        )
        #expect(
            OrderBookDataStatus.label(hasAskLevels: true, hasBidLevels: false)
                == "매도호가만 수신"
        )
        #expect(
            OrderBookDataStatus.label(hasAskLevels: false, hasBidLevels: true)
                == "매수호가만 수신"
        )
    }

    @Test func restRateLimitSettingsHaveEnvironmentDefaultsAndLegacyFallbacks() throws {
        let defaults = SystemRuntimeSettings.default
        #expect(defaults.mockRestRequestsPerSecond == 1)
        #expect(defaults.productionRestRequestsPerSecond == 5)

        let encoded = try JSONEncoder().encode(defaults)
        var legacyJSON = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        legacyJSON.removeValue(forKey: "mockRestRequestsPerSecond")
        legacyJSON.removeValue(forKey: "productionRestRequestsPerSecond")
        let legacyData = try JSONSerialization.data(withJSONObject: legacyJSON)
        let legacySettings = try JSONDecoder().decode(SystemRuntimeSettings.self, from: legacyData)
        #expect(legacySettings.mockRestRequestsPerSecond == 1)
        #expect(legacySettings.productionRestRequestsPerSecond == 5)

        legacyJSON["mockRestRequestsPerSecond"] = 0
        legacyJSON["productionRestRequestsPerSecond"] = -2
        let invalidData = try JSONSerialization.data(withJSONObject: legacyJSON)
        let normalizedSettings = try JSONDecoder().decode(SystemRuntimeSettings.self, from: invalidData)
        #expect(normalizedSettings.mockRestRequestsPerSecond == 1)
        #expect(normalizedSettings.productionRestRequestsPerSecond == 1)
    }

    @Test func restRateLimiterUsesEnvironmentSettingsAndAppliesRuntimeChangeToQueuedCalls() async throws {
        let defaults = SystemRuntimeSettings.default
        let mockLimiter = ApiRateLimiter.forEnvironment(isMockTrading: true, settings: defaults)
        let productionLimiter = ApiRateLimiter.forEnvironment(isMockTrading: false, settings: defaults)
        #expect(await mockLimiter.requestsPerSecond == 1)
        #expect(await productionLimiter.requestsPerSecond == 5)

        let limiter = ApiRateLimiter(requestsPerSecond: 1)
        let clock = ContinuousClock()
        try await limiter.acquireSlot(priority: .backgroundQuery)
        let firstGrantedAt = clock.now

        let queuedCall = Task {
            try await limiter.acquireSlot(priority: .backgroundQuery)
            return clock.now
        }
        await Task.yield()
        await limiter.updateRequestsPerSecond(2)

        let secondGrantedAt = try await queuedCall.value
        let elapsed = firstGrantedAt.duration(to: secondGrantedAt)
        let elapsedSeconds = Double(elapsed.components.seconds)
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000_000.0
        #expect(elapsedSeconds >= 0.50)
        #expect(await limiter.requestsPerSecond == 2)
    }

    @Test func restRateLimiterPreservesPriorityAndSpacingAfterIncreasingLimit() async throws {
        let limiter = ApiRateLimiter(requestsPerSecond: 1)
        let clock = ContinuousClock()
        try await limiter.acquireSlot(priority: .backgroundQuery)

        let backgroundCall = Task {
            try await limiter.acquireSlot(priority: .backgroundQuery)
            return clock.now
        }
        let criticalSellCall = Task {
            try await limiter.acquireSlot(priority: .criticalSell)
            return clock.now
        }
        await Task.yield()
        await Task.yield()
        await limiter.updateRequestsPerSecond(5)

        let criticalSellGrantedAt = try await criticalSellCall.value
        let backgroundGrantedAt = try await backgroundCall.value
        let elapsed = criticalSellGrantedAt.duration(to: backgroundGrantedAt)
        let elapsedSeconds = Double(elapsed.components.seconds)
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000_000.0
        #expect(elapsedSeconds >= 0.19)
        #expect(await limiter.requestsPerSecond == 5)
    }

}

@Suite
struct ProgressiveQuoteUpdateTests {
    @Test func officialQuoteUpdatesMergeFieldsIncrementallyAndRejectOtherSymbols() {
        var snapshot = OfficialStockQuoteSnapshot.empty(symbol: "005930")
        let basicInfo = OfficialStockBasicInfoUpdate(
            symbol: "005930",
            stockName: "삼성전자",
            currentPrice: 70_000,
            basePrice: 69_000,
            openPrice: 69_500,
            highPrice: 70_500,
            lowPrice: 69_000
        )
        snapshot = snapshot.applying(.basicInfo(basicInfo))

        #expect(snapshot.stockName == "삼성전자")
        #expect(snapshot.currentPrice == 70_000)
        #expect(snapshot.askLevels.isEmpty)

        let ask = OrderBookLevel(price: 70_100, volume: 500)
        let bid = OrderBookLevel(price: 70_000, volume: 700)
        snapshot = snapshot.applying(.orderBook(
            OfficialOrderBookUpdate(
                symbol: "005930",
                totalAskVolume: 1_000,
                totalBidVolume: 1_500,
                askLevels: [ask],
                bidLevels: [bid]
            )
        ))

        #expect(snapshot.currentPrice == 70_000)
        #expect(snapshot.askLevels == [ask])
        #expect(snapshot.bidLevels == [bid])

        let trade = RecentTradeTickRecord(price: 70_000, volume: 10, isBuyExecution: true)
        snapshot = snapshot.applying(.recentTrades(
            OfficialRecentTradesUpdate(
                symbol: "005930",
                recentTrades: [trade],
                buyPressure: 1.25
            )
        ))

        #expect(snapshot.askLevels == [ask])
        #expect(snapshot.recentTrades == [trade])
        #expect(snapshot.buyPressure == 1.25)
        #expect(snapshot.applying(.orderBook(
            OfficialOrderBookUpdate(
                symbol: "000660",
                totalAskVolume: 1,
                totalBidVolume: 2,
                askLevels: [],
                bidLevels: []
            )
        )) == snapshot)
    }

    @Test @MainActor func officialQuoteEnrichmentPreservesRealtimeValuesAndFillsMissingFields() {
        let realtimeAsk = OrderBookLevel(price: 102, volume: 30)
        let realtime = SymbolLiveMetrics(
            symbol: "005930",
            lastUpdated: Date(),
            currentPrice: 102,
            intradayOpenPrice: 0,
            intradayHighPrice: 105,
            intradayLowPrice: 96,
            vwapPrice: 101,
            vwapDeviationPercent: 0.5,
            angleMA3: 0.1,
            angleMA5: 0.2,
            angleMA20: 0.3,
            bidAskRatio: 3.2,
            buyPressure: 1.8,
            defenseRatio: 1,
            cancellationRate: 0,
            sentimentScore: 60,
            sentimentRegime: .neutral,
            totalAskVolume: 0,
            totalBidVolume: 250,
            askLevels: [realtimeAsk],
            bidLevels: [],
            recentTrades: []
        )
        let official = OfficialStockQuoteSnapshot(
            symbol: "005930",
            stockName: "삼성전자",
            currentPrice: 99,
            basePrice: 98,
            openPrice: 97,
            highPrice: 103,
            lowPrice: 95,
            totalAskVolume: 100,
            totalBidVolume: 200,
            askLevels: [OrderBookLevel(price: 100, volume: 10)],
            bidLevels: [OrderBookLevel(price: 99, volume: 20)],
            recentTrades: [RecentTradeTickRecord(price: 99, volume: 5, isBuyExecution: false)],
            buyPressure: 1.2
        )

        let merged = MarketFeedBatchProcessor.enrichingMetrics(realtime, with: official)

        #expect(merged.currentPrice == 102)
        #expect(merged.intradayOpenPrice == 97)
        #expect(merged.intradayHighPrice == 105)
        #expect(merged.intradayLowPrice == 96)
        #expect(merged.askLevels == [realtimeAsk])
        #expect(merged.bidLevels == official.bidLevels)
        #expect(merged.recentTrades == official.recentTrades)
        #expect(merged.totalAskVolume == 100)
        #expect(merged.totalBidVolume == 250)
        #expect(merged.bidAskRatio == 3.2)
        #expect(merged.buyPressure == 1.8)
    }
}
