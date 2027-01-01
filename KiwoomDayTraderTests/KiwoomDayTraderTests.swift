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
}
