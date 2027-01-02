// ============================================================================
// 파일명: KiwoomAPISpecMonitor.swift
// 설명: 키움 공식 GitHub API 명세를 파싱하고 앱 사용 TR의 요청·응답 스키마 변경을 알리는 모듈
// 변경이력:
// 1. 2027-01-01 11:46, Copilot SDK (VS Code) - 공식 API 명세의 앱 사용 TR 변경 감시 및 설정 화면 알림 추가
// 2. 2027-01-01 14:00, Copilot SDK (VS Code) - 공식 meta.API 명칭을 로그 포맷터가 읽을 수 있도록 영구 저장
// 3. 2027-01-02 10:16, Copilot - REST와 WebSocket의 공식 계약을 정확한 API ID로 파싱하고 구조 오류를 검출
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

    // 2027-01-02 10:16, Copilot - data의 공식 명세 전체를 API ID별 비교 지문으로 변환합니다.
    static func parseFingerprints(
        from data: Data
    ) throws -> [String: KiwoomAPIContractFingerprint] {
        let spec: Spec
        do {
            spec = try JSONDecoder().decode(Spec.self, from: data)
        } catch {
            throw KiwoomAPISpecParserError.invalidSpec
        }
        guard !spec.apis.isEmpty else { throw KiwoomAPISpecParserError.invalidSpec }

        var fingerprints: [String: KiwoomAPIContractFingerprint] = [:]
        for api in spec.apis.values {
            let metadata = api.meta
            guard
                !metadata.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                !metadata.name.isEmpty, !metadata.method.isEmpty, !metadata.url.isEmpty,
                fingerprints[metadata.id] == nil
            else {
                throw KiwoomAPISpecParserError.invalidSpec
            }

            fingerprints[metadata.id] = KiwoomAPIContractFingerprint(
                name: metadata.name,
                method: metadata.method,
                url: metadata.url,
                requestHeaders: try parseFields(api.request.header),
                requestBody: try parseFields(api.request.body),
                responseHeaders: try parseFields(api.response.header),
                responseBody: try parseFields(api.response.body)
            )
        }
        return fingerprints
    }

    // 2027-01-02 10:16, Copilot - items의 필수 속성과 중첩 깊이를 검증하여 지문을 만듭니다.
    private static func parseFields(_ items: [Field]) throws -> [KiwoomAPIFieldFingerprint] {
        try items.map { item in
            guard !item.element.isEmpty, item.depth >= 0 else {
                throw KiwoomAPISpecParserError.invalidSpec
            }
            return KiwoomAPIFieldFingerprint(
                element: item.element,
                depth: item.depth,
                type: item.type,
                required: item.required,
                length: item.length,
                koreanName: item.koreanName,
                isSection: item.isSection
            )
        }
    }

    private struct Spec: Decodable {
        let apis: [String: API]
    }

    private struct API: Decodable {
        let meta: Metadata
        let request: Fields
        let response: Fields
    }

    private struct Metadata: Decodable {
        let id: String
        let name: String
        let method: String
        let url: String

        enum CodingKeys: String, CodingKey {
            case id = "API ID", name = "API 명", method = "Method", url = "URL"
        }
    }

    private struct Fields: Decodable {
        let header: [Field]
        let body: [Field]
    }

    private struct Field: Decodable {
        let element: String
        let depth: Int
        let type: String
        let required: String
        let length: String
        let koreanName: String
        let isSection: Bool

        enum CodingKeys: String, CodingKey {
            case element, depth, type, required, length
            case koreanName = "한글명", isSection = "is_section"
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

    private let defaults: UserDefaults
    private let session: URLSession
    private var lastSeenSHA: String?
    private var lastSnapshot: [String: KiwoomAPIContractFingerprint] = [:]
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

        if let snapshotData = defaults.data(forKey: StorageKey.snapshot) {
            do {
                self.lastSnapshot = try JSONDecoder().decode(
                    [String: KiwoomAPIContractFingerprint].self,
                    from: snapshotData
                )
                defaults.set(self.lastSnapshot.mapValues(\.name), forKey: StorageKey.apiNames)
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

            if latestSHA == lastSeenSHA, !lastSnapshot.isEmpty {
                checkError = nil
                defaults.removeObject(forKey: StorageKey.checkError)
                updateStatusForSuccessfulCheck()
                return
            }

            let specData = try await fetchSpec(at: latestSHA)
            let allFingerprints = try KiwoomAPISpecParser.parseFingerprints(from: specData)
            let newSnapshot = allFingerprints.filter { Self.trackedTRCodes.contains($0.key) }
            guard !newSnapshot.isEmpty else {
                throw MonitorError.noTrackedTRs
            }
            let missingCodes = Self.trackedTRCodes.subtracting(newSnapshot.keys)

            if lastSeenSHA == nil || lastSnapshot.isEmpty {
                lastSnapshot = newSnapshot
                lastSeenSHA = latestSHA
                missingTRCodes = missingCodes.sorted()
                try persistSnapshot()
                checkError = nil
                defaults.removeObject(forKey: StorageKey.checkError)
                statusMessage = "공식 API 명세 기준선을 저장했습니다. 이후 변경부터 감시합니다."
                persistStatus()
                return
            }

            let changedCodes = Self.trackedTRCodes.filter {
                lastSnapshot[$0] != newSnapshot[$0]
            }
            if !changedCodes.isEmpty {
                changedTRCodes = Array(Set(changedTRCodes).union(changedCodes)).sorted()
                isUpdatePending = true
            }

            lastSnapshot = newSnapshot
            lastSeenSHA = latestSHA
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
        defaults.set(lastSnapshot.mapValues(\.name), forKey: StorageKey.apiNames)
        defaults.set(lastSeenSHA, forKey: StorageKey.lastSeenSHA)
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
            statusMessage = "앱 사용 TR 명세 변경을 검토해야 합니다: \(changedTRCodes.joined(separator: ", "))"
        } else {
            statusMessage = "마지막 확인 이후 앱 사용 TR 명세 변경이 없습니다."
        }
        persistStatus()
    }

    private static func isValidCommitSHA(_ sha: String) -> Bool {
        (40...64).contains(sha.count) && sha.allSatisfy(\.isHexDigit)
    }
}
