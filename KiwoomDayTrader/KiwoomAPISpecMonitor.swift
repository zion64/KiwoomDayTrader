// ============================================================================
// 파일명: KiwoomAPISpecMonitor.swift
// 설명: 키움 공식 API 명세의 REST 변경 감시와 실시간 FID 진단 메타데이터 조회를 담당하는 모듈
// 변경이력:
// 1. 2027-01-01 11:46, Copilot SDK (VS Code) - 공식 API 명세의 앱 사용 TR 변경 감시 및 설정 화면 알림 추가
// 2. 2027-01-01 14:00, Copilot SDK (VS Code) - 공식 meta.API 명칭을 로그 포맷터가 읽을 수 있도록 영구 저장
// 3. 2027-01-02 19:17, Copilot - 공식 명세의 WebSocket FID 설명을 진단용으로 파싱·캐시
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

struct KiwoomRealtimeFIDDescription: Codable, Equatable, Sendable {
    let koreanName: String
    let description: String
}

struct KiwoomRealtimeAPIMetadata: Codable, Equatable, Sendable {
    let koreanName: String
    let fields: [String: KiwoomRealtimeFIDDescription]
}

nonisolated final class KiwoomRealtimeFieldMetadataStore: @unchecked Sendable {
    static let shared = KiwoomRealtimeFieldMetadataStore()

    private let lock = NSLock()
    private var metadata: [String: KiwoomRealtimeAPIMetadata] = [:]

    /// 2027-01-02 19:17, Copilot: 공식 명세에서 파싱한 진단 전용 메타데이터를 메모리에 교체합니다.
    func replace(with metadata: [String: KiwoomRealtimeAPIMetadata]) {
        lock.lock()
        defer { lock.unlock() }
        self.metadata = metadata
    }

    /// 2027-01-02 19:17, Copilot: 대소문자를 보존한 API ID로 진단 메타데이터를 조회합니다.
    func metadata(for apiID: String) -> KiwoomRealtimeAPIMetadata? {
        lock.lock()
        defer { lock.unlock() }
        return metadata[apiID]
    }

    /// 2027-01-02 19:17, Copilot: 진단 메타데이터가 아직 로드되지 않았는지 반환합니다.
    var isEmpty: Bool {
        lock.lock()
        defer { lock.unlock() }
        return metadata.isEmpty
    }
}

enum KiwoomAPISpecParser {
    static let trackedTRCodes: Set<String> = [
        "au10001", "au10002", "kt10000", "kt10001", "kt10002", "kt10003",
        "kt00004", "ka10001", "ka10003", "ka10004", "ka10080", "ka10099", "ka20001"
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
                trackedTRCodes.contains(trCode),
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

    /// 2027-01-02 19:17, Copilot: 공식 JSON의 meta API ID와 response.values FID 설명을 추출합니다.
    static func parseRealtimeFieldMetadata(
        from data: Data
    ) throws -> [String: KiwoomRealtimeAPIMetadata] {
        guard
            let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let apis = root["apis"] as? [String: [String: Any]]
        else {
            throw KiwoomAPISpecParserError.invalidRealtimeSpec
        }

        var result: [String: KiwoomRealtimeAPIMetadata] = [:]
        for api in apis.values {
            guard
                let response = api["response"] as? [String: Any],
                let body = response["body"] as? [[String: Any]]
            else {
                continue
            }

            var isValuesSection = false
            var fields: [String: KiwoomRealtimeFIDDescription] = [:]
            for item in body {
                guard let depth = item["depth"] as? Int else { continue }
                guard let element = item["element"] as? String else {
                    if depth == 2 && isValuesSection {
                        throw KiwoomAPISpecParserError.invalidRealtimeSpec
                    }
                    continue
                }

                if depth == 0 {
                    isValuesSection = false
                } else if depth == 1 {
                    isValuesSection = element == "values"
                } else if depth == 2 && isValuesSection {
                    guard fields[element] == nil else {
                        throw KiwoomAPISpecParserError.duplicateRealtimeFID(element)
                    }
                    fields[element] = KiwoomRealtimeFIDDescription(
                        koreanName: item["한글명"] as? String ?? "",
                        description: item["description"] as? String ?? ""
                    )
                }
            }

            guard !fields.isEmpty else { continue }
            guard
                let metadata = api["meta"] as? [String: Any],
                let apiID = metadata["API ID"] as? String,
                !apiID.isEmpty,
                let koreanName = metadata["API 명"] as? String,
                !koreanName.isEmpty
            else {
                throw KiwoomAPISpecParserError.invalidRealtimeSpec
            }
            guard result[apiID] == nil else {
                throw KiwoomAPISpecParserError.duplicateRealtimeAPIID(apiID)
            }
            result[apiID] = KiwoomRealtimeAPIMetadata(koreanName: koreanName, fields: fields)
        }

        guard !result.isEmpty else {
            throw KiwoomAPISpecParserError.invalidRealtimeSpec
        }
        return result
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
    case invalidRealtimeSpec
    case duplicateRealtimeAPIID(String)
    case duplicateRealtimeFID(String)

    var errorDescription: String? {
        switch self {
        case .invalidSpec:
            "공식 API 명세 JSON 형식이 올바르지 않습니다."
        case .invalidRealtimeSpec:
            "공식 API 명세의 실시간 FID 구조가 올바르지 않습니다."
        case .duplicateRealtimeAPIID(let apiID):
            "공식 API 명세에 중복된 실시간 API ID가 있습니다: \(apiID)"
        case .duplicateRealtimeFID(let fid):
            "공식 API 명세에 중복된 실시간 FID가 있습니다: \(fid)"
        }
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
        static let realtimeFieldMetadata = "kiwoom.apiSpecMonitor.realtimeFieldMetadata"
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
    private let realtimeFieldMetadataStore: KiwoomRealtimeFieldMetadataStore
    private var lastSeenSHA: String?
    private var lastSnapshot: [String: KiwoomAPIContractFingerprint] = [:]
    private var snapshotLoadFailed = false

    init(
        defaults: UserDefaults = .standard,
        session: URLSession = .shared,
        realtimeFieldMetadataStore: KiwoomRealtimeFieldMetadataStore = .shared
    ) {
        self.defaults = defaults
        self.session = session
        self.realtimeFieldMetadataStore = realtimeFieldMetadataStore
        self.lastCheckedAt = defaults.object(forKey: StorageKey.lastAttempt) as? Date
        self.statusMessage = defaults.string(forKey: StorageKey.statusMessage) ?? "아직 공식 API 명세를 확인하지 않았습니다."
        self.checkError = defaults.string(forKey: StorageKey.checkError)
        self.changedTRCodes = defaults.stringArray(forKey: StorageKey.pendingTRCodes) ?? []
        self.missingTRCodes = defaults.stringArray(forKey: StorageKey.missingTRCodes) ?? []
        self.isUpdatePending = defaults.bool(forKey: StorageKey.isUpdatePending)
        self.lastSeenSHA = defaults.string(forKey: StorageKey.lastSeenSHA)

        if let metadataData = defaults.data(forKey: StorageKey.realtimeFieldMetadata) {
            do {
                let metadata = try JSONDecoder().decode(
                    [String: KiwoomRealtimeAPIMetadata].self,
                    from: metadataData
                )
                realtimeFieldMetadataStore.replace(with: metadata)
            } catch {
                let message = "저장된 실시간 FID 명세 메타데이터를 읽을 수 없습니다."
                self.checkError = message
                self.statusMessage = "공식 API 명세 확인 실패: " + message
            }
        }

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
        if !realtimeFieldMetadataStore.isEmpty,
           let lastCheckedAt,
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

            if latestSHA == lastSeenSHA,
               !lastSnapshot.isEmpty,
               !realtimeFieldMetadataStore.isEmpty {
                checkError = nil
                defaults.removeObject(forKey: StorageKey.checkError)
                updateStatusForSuccessfulCheck()
                return
            }

            let specData = try await fetchSpec(at: latestSHA)
            let newSnapshot = try KiwoomAPISpecParser.parseFingerprints(from: specData)
            let realtimeMetadata = try KiwoomAPISpecParser.parseRealtimeFieldMetadata(from: specData)
            let realtimeMetadataData = try JSONEncoder().encode(realtimeMetadata)
            defaults.set(realtimeMetadataData, forKey: StorageKey.realtimeFieldMetadata)
            realtimeFieldMetadataStore.replace(with: realtimeMetadata)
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
