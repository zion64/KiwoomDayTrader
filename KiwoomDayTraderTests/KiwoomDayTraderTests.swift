//
//  KiwoomDayTraderTests.swift
//  KiwoomDayTraderTests
//
//  Created by 안종덕 on 12/25/26.
//

import Foundation
import Testing
@testable import KiwoomDayTrader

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
                "header": [{"element": "api-id", "depth": 0, "type": "String", "required": "Y", "length": "10", "한글명": "TR명"}],
                "body": [{"element": "stk_cd", "depth": 0, "type": "String", "required": "Y", "length": "20", "한글명": "종목코드", "description": "excluded"}]
              },
              "response": {
                "header": [],
                "body": [{"element": "bid_req_base_tm", "depth": 0, "type": "String", "required": "N", "length": "20", "한글명": "호가잔량기준시간"}]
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
                    "body": [{"element": "bid_req_base_tm", "depth": 0, "type": "\(responseType)", "required": "N", "length": "20", "한글명": "호가잔량기준시간"}]
                  }
                }
              }
            }
            """
            return try #require(KiwoomAPISpecParser.parseFingerprints(from: Data(json.utf8))["ka10004"])
        }

        #expect(try fingerprint(responseType: "String") != fingerprint(responseType: "Number"))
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
