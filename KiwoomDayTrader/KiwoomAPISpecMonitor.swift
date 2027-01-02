// ============================================================================
// 파일명: KiwoomAPISpecMonitor.swift
// 설명: 키움 공식 GitHub REST·WebSocket API 명세의 요청·응답 스키마 변경을 알리는 모듈
// 변경이력:
// 1. 2027-01-01 11:46, Copilot SDK (VS Code) - 공식 API 명세의 앱 사용 TR 변경 감시 및 설정 화면 알림 추가
// 2. 2027-01-01 14:00, Copilot SDK (VS Code) - 공식 meta.API 명칭을 로그 포맷터가 읽을 수 있도록 영구 저장
// 3. 2027-01-02 19:14, Copilot - 기존 REST 기준선을 보존하면서 WebSocket TR 명세 변경 감시 추가
// ============================================================================

import Combine
import Foundation

struct KiwoomAPIFieldFingerprint: Codable, Equatable {
    let element: String
    let depth: Int
    let type: String
    let required: String
    let length: String
    let koreanName: String
    let isSection: Bool
}

struct KiwoomAPIContractFingerprint: Codable, Equatable {
    let name: String
    let method: String
    let url: String
    let requestHeaders: [KiwoomAPIFieldFingerprint]
    let requestBody: [KiwoomAPIFieldFingerprint]
    let responseHeaders: [KiwoomAPIFieldFingerprint]
    let responseBody: [KiwoomAPIFieldFingerprint]
}

enum KiwoomAPISpecParser {
    static let trackedTRCodes: Set<String> = [
        "au10001", "au10002", "kt10000", "kt10001", "kt10002", "kt10003",
        "kt00004", "ka10001", "ka10003", "ka10004", "ka10080", "ka10099", "ka20001"
    ]
    static let trackedWebSocketTRCodes: Set<String> = [
        "00", "04", "0A", "0B", "0C", "0D", "0E", "0F", "0G", "0H",
        "0I", "0J", "0U", "0g", "0m", "0s", "0u", "0w", "1h"
    ]

    static func parseFingerprints(
        from data: Data
    ) throws -> [String: KiwoomAPIContractFingerprint] {
        guard
            let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let apis = root["apis"] as? [String: [String: Any]]
        else {
            throw KiwoomAPISpecParserError.invalidSpec
        }

        var fingerprints: [String: KiwoomAPIContractFingerprint] = [:]
        for api in apis.values {
            guard
                let metadata = api["meta"] as? [String: Any],
                let trCode = metadata["API ID"] as? String,
                (trackedTRCodes.contains(trCode) || trackedWebSocketTRCodes.contains(trCode)),
                let name = metadata["API 명"] as? String,
                let method = metadata["Method"] as? String,
                let url = metadata["URL"] as? String,
                let request = api["request"] as? [String: Any],
                let response = api["response"] as? [String: Any]
            else {
                continue
            }

            fingerprints[trCode] = KiwoomAPIContractFingerprint(
                name: name,
                method: method,
                url: url,
                requestHeaders: parseFields(request["header"]),
                requestBody: parseFields(request["body"]),
                responseHeaders: parseFields(response["header"]),
                responseBody: parseFields(response["body"])
            )
        }
        return fingerprints
    }

    private static func parseFields(_ value: Any?) -> [KiwoomAPIFieldFingerprint] {
        guard let items = value as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let element = item["element"] as? String else { return nil }
            return KiwoomAPIFieldFingerprint(
                element: element,
                depth: item["depth"] as? Int ?? 0,
                type: item["type"] as? String ?? "",
                required: item["required"] as? String ?? "",
                length: item["length"] as? String ?? "",
                koreanName: item["한글명"] as? String ?? "",
                isSection: item["is_section"] as? Bool ?? false
            )
        }
    }
}

private enum KiwoomAPISpecParserError: LocalizedError {
    case invalidSpec

    var errorDescription: String? {
        "공식 API 명세 JSON 형식이 올바르지 않습니다."
    }
}

@MainActor
final class KiwoomAPISpecMonitor: ObservableObject {
    static let trackedTRCodes = KiwoomAPISpecParser.trackedTRCodes
    static let trackedWebSocketTRCodes = KiwoomAPISpecParser.trackedWebSocketTRCodes

    static let officialSpecURL = URL(string:
        "https://github.com/Kiwoom-Securities/Kiwoom-REST-API/blob/main/kiwoom/_data/kiwoom_api_spec.json"
    )!

    static func persistedAPINameMap(defaults: UserDefaults = .standard) -> [String: String] {
        guard let storedNames = defaults.dictionary(forKey: StorageKey.apiNames) else { return [:] }
        return storedNames.compactMapValues { $0 as? String }
    }

    private enum StorageKey {
        static let lastAttempt = "kiwoom.apiSpecMonitor.lastAttempt"
        static let lastSeenSHA = "kiwoom.apiSpecMonitor.lastSeenSHA"
        static let snapshot = "kiwoom.apiSpecMonitor.snapshot"
        static let webSocketBaselineCodes = "kiwoom.apiSpecMonitor.webSocketBaselineCodes"
        static let apiNames = "kiwoom.apiSpecMonitor.apiNames"
        static let pendingTRCodes = "kiwoom.apiSpecMonitor.pendingTRCodes"
        static let isUpdatePending = "kiwoom.apiSpecMonitor.isUpdatePending"
        static let missingTRCodes = "kiwoom.apiSpecMonitor.missingTRCodes"
        static let statusMessage = "kiwoom.apiSpecMonitor.statusMessage"
        static let checkError = "kiwoom.apiSpecMonitor.checkError"
    }

    private struct CommitSummary: Decodable {
        let sha: String
    }

    private enum MonitorError: LocalizedError {
        case invalidURL
        case invalidResponse
        case httpStatus(Int)
        case noCommit
        case invalidCommitSHA
        case noTrackedTRs
        case corruptedSavedSnapshot

        var errorDescription: String? {
            switch self {
            case .invalidURL:
                return "공식 명세 주소를 만들 수 없습니다."
            case .invalidResponse:
                return "GitHub에서 올바르지 않은 응답을 받았습니다."
            case .httpStatus(let status):
                return "GitHub 요청이 HTTP \(status) 오류로 실패했습니다."
            case .noCommit:
                return "공식 API 명세 파일의 변경 이력을 찾을 수 없습니다."
            case .invalidCommitSHA:
                return "GitHub 응답에 유효한 명세 커밋 ID가 없습니다."
            case .noTrackedTRs:
                return "공식 명세에서 앱이 사용하는 TR을 찾지 못해 기준선을 갱신하지 않았습니다."
            case .corruptedSavedSnapshot:
                return "저장된 API 명세 기준선이 손상되어 변경을 안전하게 비교할 수 없습니다."
            }
        }
    }

    @Published private(set) var isChecking = false
    @Published private(set) var lastCheckedAt: Date?
    @Published private(set) var statusMessage: String
    @Published private(set) var checkError: String?
    @Published private(set) var changedTRCodes: [String]
    @Published private(set) var missingTRCodes: [String]
    @Published private(set) var isUpdatePending: Bool

    var changedRESTTRCodes: [String] { changedTRCodes.filter(Self.trackedTRCodes.contains) }
    var changedWebSocketTRCodes: [String] { changedTRCodes.filter(Self.trackedWebSocketTRCodes.contains) }
    var missingRESTTRCodes: [String] { missingTRCodes.filter(Self.trackedTRCodes.contains) }
    var missingWebSocketTRCodes: [String] { missingTRCodes.filter(Self.trackedWebSocketTRCodes.contains) }

    private let defaults: UserDefaults
    private let session: URLSession
    private var lastSeenSHA: String?
    private var lastSnapshot: [String: KiwoomAPIContractFingerprint] = [:]
    private var webSocketBaselineCodes: Set<String>?
    private var snapshotLoadFailed = false

    init(defaults: UserDefaults = .standard, session: URLSession = .shared) {
        self.defaults = defaults
        self.session = session
        self.lastCheckedAt = defaults.object(forKey: StorageKey.lastAttempt) as? Date
        self.statusMessage = defaults.string(forKey: StorageKey.statusMessage) ?? "아직 공식 API 명세를 확인하지 않았습니다."
        self.checkError = defaults.string(forKey: StorageKey.checkError)
        self.changedTRCodes = defaults.stringArray(forKey: StorageKey.pendingTRCodes) ?? []
        self.missingTRCodes = defaults.stringArray(forKey: StorageKey.missingTRCodes) ?? []
        self.isUpdatePending = defaults.bool(forKey: StorageKey.isUpdatePending)
        self.lastSeenSHA = defaults.string(forKey: StorageKey.lastSeenSHA)
        self.webSocketBaselineCodes = defaults.stringArray(forKey: StorageKey.webSocketBaselineCodes).map(Set.init)

        if let snapshotData = defaults.data(forKey: StorageKey.snapshot) {
            do {
                self.lastSnapshot = try JSONDecoder().decode(
                    [String: KiwoomAPIContractFingerprint].self,
                    from: snapshotData
                )
                defaults.set(self.restAPINameMap(), forKey: StorageKey.apiNames)
            } catch {
                self.snapshotLoadFailed = true
            }
        }
    }

    func checkIfNeeded() async {
        guard !isChecking else { return }
        if let lastCheckedAt,
           Date().timeIntervalSince(lastCheckedAt) < 24 * 60 * 60 {
            return
        }
        await checkNow()
    }

    func checkNow() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }

        let attemptDate = Date()
        lastCheckedAt = attemptDate
        defaults.set(attemptDate, forKey: StorageKey.lastAttempt)

        do {
            guard !snapshotLoadFailed else {
                throw MonitorError.corruptedSavedSnapshot
            }

            let latestSHA = try await fetchLatestCommitSHA()
            guard Self.isValidCommitSHA(latestSHA) else {
                throw MonitorError.invalidCommitSHA
            }

            if latestSHA == lastSeenSHA, !lastSnapshot.isEmpty, webSocketBaselineCodes != nil {
                checkError = nil
                defaults.removeObject(forKey: StorageKey.checkError)
                updateStatusForSuccessfulCheck()
                return
            }

            let specData = try await fetchSpec(at: latestSHA)
            let newSnapshot = try KiwoomAPISpecParser.parseFingerprints(from: specData)
            guard !Self.trackedTRCodes.isDisjoint(with: newSnapshot.keys) else {
                throw MonitorError.noTrackedTRs
            }
            let missingCodes = Self.trackedTRCodes.union(Self.trackedWebSocketTRCodes).subtracting(newSnapshot.keys)
            let newWebSocketCodes = Self.trackedWebSocketTRCodes.intersection(newSnapshot.keys)

            if lastSeenSHA == nil || lastSnapshot.isEmpty {
                lastSnapshot = newSnapshot
                lastSeenSHA = latestSHA
                webSocketBaselineCodes = newWebSocketCodes
                missingTRCodes = missingCodes.sorted()
                try persistSnapshot()
                checkError = nil
                defaults.removeObject(forKey: StorageKey.checkError)
                statusMessage = "공식 API 명세 기준선을 저장했습니다. 이후 변경부터 감시합니다."
                persistStatus()
                return
            }

            let changedRESTCodes = Self.trackedTRCodes.filter {
                lastSnapshot[$0] != newSnapshot[$0]
            }
            let changedWebSocketCodes = (webSocketBaselineCodes ?? []).filter {
                lastSnapshot[$0] != newSnapshot[$0]
            }
            let changedCodes = changedRESTCodes.union(changedWebSocketCodes)
            if !changedCodes.isEmpty {
                changedTRCodes = Array(Set(changedTRCodes).union(changedCodes)).sorted()
                isUpdatePending = true
            }

            lastSnapshot = newSnapshot
            lastSeenSHA = latestSHA
            webSocketBaselineCodes = (webSocketBaselineCodes ?? []).union(newWebSocketCodes)
            missingTRCodes = missingCodes.sorted()
            try persistSnapshot()
            checkError = nil
            defaults.removeObject(forKey: StorageKey.checkError)
            updateStatusForSuccessfulCheck()
        } catch {
            let message = error.localizedDescription
            checkError = message
            statusMessage = "공식 API 명세 확인 실패: \(message)"
            defaults.set(message, forKey: StorageKey.checkError)
            persistStatus()
        }
    }

    func markUpdatesReviewed() {
        changedTRCodes = []
        isUpdatePending = false
        statusMessage = "변경 알림을 확인 처리했습니다. 앱 설정과 매매 로직은 자동으로 변경되지 않았습니다."
        persistStatus()
    }

    private func fetchLatestCommitSHA() async throws -> String {
        guard var components = URLComponents(
            string: "https://api.github.com/repos/Kiwoom-Securities/Kiwoom-REST-API/commits"
        ) else {
            throw MonitorError.invalidURL
        }
        components.queryItems = [
            URLQueryItem(name: "path", value: "kiwoom/_data/kiwoom_api_spec.json"),
            URLQueryItem(name: "per_page", value: "1")
        ]
        guard let url = components.url else { throw MonitorError.invalidURL }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("KiwoomDayTrader-API-Spec-Monitor", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw MonitorError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw MonitorError.httpStatus(httpResponse.statusCode)
        }
        guard let commit = try JSONDecoder().decode([CommitSummary].self, from: data).first else {
            throw MonitorError.noCommit
        }
        return commit.sha
    }

    private func fetchSpec(at sha: String) async throws -> Data {
        let urlString = "https://raw.githubusercontent.com/Kiwoom-Securities/Kiwoom-REST-API/\(sha)/kiwoom/_data/kiwoom_api_spec.json"
        guard let url = URL(string: urlString) else { throw MonitorError.invalidURL }

        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("KiwoomDayTrader-API-Spec-Monitor", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw MonitorError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw MonitorError.httpStatus(httpResponse.statusCode)
        }
        return data
    }

    private func persistSnapshot() throws {
        let data = try JSONEncoder().encode(lastSnapshot)
        defaults.set(data, forKey: StorageKey.snapshot)
        defaults.set(restAPINameMap(), forKey: StorageKey.apiNames)
        defaults.set(lastSeenSHA, forKey: StorageKey.lastSeenSHA)
        defaults.set(webSocketBaselineCodes?.sorted(), forKey: StorageKey.webSocketBaselineCodes)
        defaults.set(missingTRCodes, forKey: StorageKey.missingTRCodes)
        defaults.set(changedTRCodes, forKey: StorageKey.pendingTRCodes)
        defaults.set(isUpdatePending, forKey: StorageKey.isUpdatePending)
    }

    private func persistStatus() {
        defaults.set(statusMessage, forKey: StorageKey.statusMessage)
        defaults.set(changedTRCodes, forKey: StorageKey.pendingTRCodes)
        defaults.set(isUpdatePending, forKey: StorageKey.isUpdatePending)
    }

    private func updateStatusForSuccessfulCheck() {
        if isUpdatePending {
            statusMessage = "REST·WebSocket TR 명세 변경을 검토해야 합니다."
        } else {
            statusMessage = "마지막 확인 이후 앱 사용 TR 명세 변경이 없습니다."
        }
        persistStatus()
    }

    private static func isValidCommitSHA(_ sha: String) -> Bool {
        (40...64).contains(sha.count) && sha.allSatisfy(\.isHexDigit)
    }

    private func restAPINameMap() -> [String: String] {
        lastSnapshot.filter { Self.trackedTRCodes.contains($0.key) }.mapValues(\.name)
    }
}
