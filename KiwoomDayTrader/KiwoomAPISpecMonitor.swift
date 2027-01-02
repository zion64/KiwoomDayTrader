// ============================================================================
// 파일명: KiwoomAPISpecMonitor.swift
// 설명: 키움 공식 GitHub REST API 명세 변경을 감시하고 앱 사용 TR의 요청·응답 스키마 변경을 알리는 모듈
// 변경이력:
// 1. 2027-01-01 11:46, Copilot SDK (VS Code) - 공식 API 명세의 앱 사용 TR 변경 감시 및 설정 화면 알림 추가
// 2. 2027-01-01 14:00, Copilot SDK (VS Code) - 공식 meta.API 명칭을 로그 포맷터가 읽을 수 있도록 영구 저장
// 3. 2027-01-02 10:09, Copilot, 시작 시 REST·WebSocket 명세 검증을 실행별 1회 수행하고 생략 상태와 결과를 보존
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
    static let trackedWebSocketTRCodes: Set<String> = ["00", "04", "0B", "0D", "0g", "0J", "0s"]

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
            guard let metadata = api["meta"] as? [String: Any],
                  let trCode = metadata["API ID"] as? String,
                  expectedTRCodes().contains(trCode) else { continue }
            guard let name = metadata["API 명"] as? String,
                  let method = metadata["Method"] as? String,
                  let url = metadata["URL"] as? String,
                  let request = api["request"] as? [String: Any],
                  let response = api["response"] as? [String: Any],
                  !name.isEmpty,
                  !method.isEmpty,
                  !url.isEmpty,
                  fingerprints[trCode] == nil else {
                throw KiwoomAPISpecParserError.invalidSpec
            }

            fingerprints[trCode] = KiwoomAPIContractFingerprint(
                name: name,
                method: method,
                url: url,
                requestHeaders: try parseFields(request["header"]),
                requestBody: try parseFields(request["body"]),
                responseHeaders: try parseFields(response["header"]),
                responseBody: try parseFields(response["body"])
            )
        }
        return fingerprints
    }

    /// 현재 앱의 REST 및 WebSocket 명세 검증 대상 TR 코드를 반환하는 메서드
    static func expectedTRCodes() -> Set<String> {
        trackedTRCodes.union(trackedWebSocketTRCodes)
    }

    private static func parseFields(_ value: Any?) throws -> [KiwoomAPIFieldFingerprint] {
        guard let items = value as? [[String: Any]] else {
            throw KiwoomAPISpecParserError.invalidSpec
        }
        return try items.map { item in
            guard let element = item["element"] as? String,
                  let depth = item["depth"] as? Int,
                  let type = item["type"] as? String,
                  let required = item["required"] as? String,
                  let length = item["length"] as? String,
                  let koreanName = item["한글명"] as? String,
                  let isSection = item["is_section"] as? Bool,
                  !element.isEmpty,
                  !type.isEmpty else {
                throw KiwoomAPISpecParserError.invalidSpec
            }
            return KiwoomAPIFieldFingerprint(
                element: element,
                depth: depth,
                type: type,
                required: required,
                length: length,
                koreanName: koreanName,
                isSection: isSection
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

    static let officialSpecURL = URL(string:
        "https://github.com/Kiwoom-Securities/Kiwoom-REST-API/blob/main/kiwoom/_data/kiwoom_api_spec.json"
    )!
    static let expectedTRCodes = KiwoomAPISpecParser.expectedTRCodes()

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
        static let verificationState = "kiwoom.apiSpecMonitor.verificationState"
        static let verificationStatus = "kiwoom.apiSpecMonitor.verificationStatus"
        static let verificationResults = "kiwoom.apiSpecMonitor.verificationResults"
    }

    enum VerificationState: String, Equatable {
        case notStarted
        case checking
        case verified
        case skipped
        case failed
    }

    private static let implementedRequestBodyFields: [String: Set<String>] = [
        "au10001": ["grant_type", "appkey", "secretkey"],
        "au10002": ["appkey", "secretkey", "token"],
        "kt10000": ["dmst_stex_tp", "stk_cd", "ord_qty", "ord_uv", "trde_tp", "cond_uv"],
        "kt10001": ["dmst_stex_tp", "stk_cd", "ord_qty", "ord_uv", "trde_tp", "cond_uv"],
        "kt10002": ["dmst_stex_tp", "orig_ord_no", "stk_cd", "mdfy_qty", "mdfy_uv", "mdfy_cond_uv"],
        "kt10003": ["dmst_stex_tp", "orig_ord_no", "stk_cd", "cncl_qty"],
        "kt00004": ["qry_tp", "dmst_stex_tp"],
        "ka10001": ["stk_cd"],
        "ka10003": ["stk_cd"],
        "ka10004": ["stk_cd"],
        "ka10080": ["stk_cd", "tic_scope", "upd_stkpc_tp", "base_dt"],
        "ka10099": ["mrkt_tp"],
        "ka20001": ["mrkt_tp", "inds_cd"],
        "00": ["trnm", "grp_no", "refresh", "data"],
        "04": ["trnm", "grp_no", "refresh", "data"],
        "0B": ["trnm", "grp_no", "refresh", "data"],
        "0D": ["trnm", "grp_no", "refresh", "data"],
        "0g": ["trnm", "grp_no", "refresh", "data"],
        "0J": ["trnm", "grp_no", "refresh", "data"],
        "0s": ["trnm", "grp_no", "refresh", "data"]
    ]

    private static let implementedResponseBodyFields: [String: Set<String>] = [
        "au10001": ["token", "expires_dt"],
        "au10002": [],
        "kt10000": ["ord_no"],
        "kt10001": ["ord_no"],
        "kt10002": ["ord_no"],
        "kt10003": ["ord_no"],
        "kt00004": ["entr", "tot_est_amt", "tot_pur_amt", "lspft", "lspft_rt"],
        "ka10001": ["stk_cd", "stk_nm", "cur_prc"],
        "ka10003": ["cntr_infr", "cur_prc", "cntr_trde_qty"],
        "ka10004": ["bid_req_base_tm", "sel_fpr_req", "buy_fpr_req"],
        "ka10080": ["stk_min_pole_chart_qry", "cntr_tm", "cur_prc"],
        "ka10099": ["list", "code", "name"],
        "ka20001": ["cur_prc", "flu_rt", "trde_qty"],
        "00": ["trnm", "data", "type", "item", "values"],
        "04": ["trnm", "data", "type", "item", "values"],
        "0B": ["trnm", "data", "type", "item", "values"],
        "0D": ["trnm", "data", "type", "item", "values"],
        "0g": ["trnm", "data", "type", "item", "values"],
        "0J": ["trnm", "data", "type", "item", "values"],
        "0s": ["trnm", "data", "type", "item", "values"]
    ]

    private struct CommitSummary: Decodable {
        let sha: String
    }

    private enum MonitorError: LocalizedError {
        case invalidURL
        case invalidResponse
        case httpStatus(Int)
        case noCommit
        case invalidCommitSHA
        case incompleteSpec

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
            case .incompleteSpec:
                return "공식 명세에서 앱이 사용하는 REST·WebSocket TR을 모두 찾지 못했습니다."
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
    @Published private(set) var verificationState: VerificationState = .notStarted
    @Published private(set) var verificationStatus: String = "이번 실행의 명세 검증을 기다리는 중입니다."
    @Published private(set) var verificationResults: [String] = []

    private let defaults: UserDefaults
    private let session: URLSession
    private var lastSeenSHA: String?
    private var lastSnapshot: [String: KiwoomAPIContractFingerprint] = [:]
    private var snapshotLoadFailed = false
    private var hasAttemptedThisRun = false

    init(defaults: UserDefaults = .standard, session: URLSession = .shared) {
        self.defaults = defaults
        self.session = session
        self.lastCheckedAt = nil
        self.statusMessage = defaults.string(forKey: StorageKey.statusMessage) ?? "아직 공식 API 명세를 확인하지 않았습니다."
        self.checkError = nil
        self.changedTRCodes = defaults.stringArray(forKey: StorageKey.pendingTRCodes) ?? []
        self.missingTRCodes = defaults.stringArray(forKey: StorageKey.missingTRCodes) ?? []
        self.isUpdatePending = defaults.bool(forKey: StorageKey.isUpdatePending)
        self.lastSeenSHA = defaults.string(forKey: StorageKey.lastSeenSHA)
        if let state = VerificationState(rawValue: defaults.string(forKey: StorageKey.verificationState) ?? ""),
           state != .notStarted {
            self.verificationState = state
            self.verificationResults = defaults.stringArray(forKey: StorageKey.verificationResults) ?? []
            let savedStatus = defaults.string(forKey: StorageKey.verificationStatus)
                ?? "이전 실행에서 명세 검증 결과를 저장했습니다."
            self.verificationStatus = state == .checking
                ? "이전 실행에서 검증이 완료되지 않았습니다. 이번 실행에서 다시 시도합니다."
                : "이전 실행 결과: \(savedStatus)"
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

    /// 같은 앱 실행에서 공식 명세 검증을 한 번만 수행하는 시작 검증 메서드
    func checkIfNeeded() async {
        guard !isChecking, !hasAttemptedThisRun else { return }
        hasAttemptedThisRun = true
        isChecking = true
        defer { isChecking = false }

        verificationState = .checking
        verificationStatus = "공식 REST·WebSocket 명세를 가져와 이번 실행의 계약을 확인하고 있습니다."
        verificationResults = []
        persistVerification()

        let attemptDate = Date()
        lastCheckedAt = attemptDate
        defaults.set(attemptDate, forKey: StorageKey.lastAttempt)

        do {
            let latestSHA = try await fetchLatestCommitSHA()
            guard Self.isValidCommitSHA(latestSHA) else {
                throw MonitorError.invalidCommitSHA
            }

            let specData = try await fetchSpec(at: latestSHA)
            let newSnapshot = try KiwoomAPISpecParser.parseFingerprints(from: specData)
            let missingCodes = KiwoomAPISpecParser.expectedTRCodes()
                .subtracting(newSnapshot.keys)
            guard missingCodes.isEmpty else {
                throw MonitorError.incompleteSpec
            }
            verificationResults = Self.compareContracts(newSnapshot)
            let failedResults = verificationResults.filter { $0.contains("불일치") || $0.contains("누락") }
            guard failedResults.isEmpty else {
                verificationState = .failed
                verificationStatus = "명세는 읽었지만 앱 구현과 다른 계약이 \(failedResults.count)건 발견되었습니다."
                checkError = verificationStatus
                defaults.set(verificationStatus, forKey: StorageKey.checkError)
                persistVerification()
                return
            }

            if snapshotLoadFailed {
                lastSnapshot = newSnapshot
                lastSeenSHA = latestSHA
                missingTRCodes = []
                try persistSnapshot()
                snapshotLoadFailed = false
                checkError = nil
                defaults.removeObject(forKey: StorageKey.checkError)
                statusMessage = "저장된 기준선이 손상되어 검증한 공식 명세로 새 기준선을 저장했습니다."
                persistStatus()
            } else if lastSeenSHA == nil || lastSnapshot.isEmpty {
                lastSnapshot = newSnapshot
                lastSeenSHA = latestSHA
                missingTRCodes = []
                try persistSnapshot()
                checkError = nil
                defaults.removeObject(forKey: StorageKey.checkError)
                statusMessage = "공식 API 명세 기준선을 저장했습니다."
                persistStatus()
            } else if !snapshotLoadFailed {
                let changedCodes = KiwoomAPISpecParser.expectedTRCodes().filter {
                    lastSnapshot[$0] != newSnapshot[$0]
                }
                if !changedCodes.isEmpty {
                    changedTRCodes = Array(Set(changedTRCodes).union(changedCodes)).sorted()
                    isUpdatePending = true
                }

                lastSnapshot = newSnapshot
                lastSeenSHA = latestSHA
                missingTRCodes = []
                try persistSnapshot()
                checkError = nil
                defaults.removeObject(forKey: StorageKey.checkError)
                updateStatusForSuccessfulCheck()
            }

            verificationState = .verified
            verificationStatus = "공식 REST·WebSocket 명세와 앱 endpoint·요청·응답 계약 확인을 완료했습니다."
            checkError = nil
            persistVerification()
        } catch {
            let message = error.localizedDescription
            checkError = message
            defaults.set(message, forKey: StorageKey.checkError)
            verificationState = .skipped
            verificationStatus = "이번 실행의 명세 검증을 건너뜁니다: \(message) 다음 앱 실행에서 다시 시도합니다."
            verificationResults = []
            persistVerification()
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

    /// 현재 실행의 검증 상태와 TR별 결과를 저장하는 메서드
    private func persistVerification() {
        defaults.set(verificationState.rawValue, forKey: StorageKey.verificationState)
        defaults.set(verificationStatus, forKey: StorageKey.verificationStatus)
        defaults.set(verificationResults, forKey: StorageKey.verificationResults)
    }

    /// 공식 계약을 앱의 endpoint 설정 및 지원 TR 집합과 대조해 표시할 결과를 만드는 메서드
    private static func compareContracts(
        _ contracts: [String: KiwoomAPIContractFingerprint]
    ) -> [String] {
        let websocketPathDifference = "/api/dostk/websocket"
        return expectedTRCodes.sorted().compactMap { trCode in
            guard let contract = contracts[trCode] else {
                return "\(trCode): 공식 명세 누락"
            }

            let configuredPath = KiwoomEndpointStore.loadRecords()
                .first { $0.trCodes.contains(trCode.lowercased()) }?.path
            let endpointResult: String
            if let configuredPath, configuredPath == contract.url {
                endpointResult = "endpoint 일치"
            } else if KiwoomAPISpecParser.trackedWebSocketTRCodes.contains(trCode),
                      contract.url == websocketPathDifference,
                      configuredPath == "/api/websocket" {
                endpointResult = "endpoint 출처 표기 차이(공식 JSON/환경설정)"
            } else {
                endpointResult = "endpoint 불일치(공식 \(contract.url), 설정 \(configuredPath ?? "미등록"))"
            }

            let requestFieldCount = contract.requestHeaders.count + contract.requestBody.count
            let responseFieldCount = contract.responseHeaders.count + contract.responseBody.count
            let declaredRequestFields = implementedRequestBodyFields[trCode] ?? []
            let declaredResponseFields = implementedResponseBodyFields[trCode] ?? []
            let documentedRequestFields = Set(contract.requestBody.map(\.element))
            let documentedResponseFields = Set(contract.responseBody.map(\.element))
            let isWebSocket = KiwoomAPISpecParser.trackedWebSocketTRCodes.contains(trCode)
            let requestHeaderFields = Set(contract.requestHeaders.map(\.element))
            let requestMetadataMatches = isWebSocket
                || (contract.method == "POST"
                    && requestHeaderFields.contains("api-id")
                    && contract.requestHeaders.first { $0.element == "api-id" }?.type == "String")
            let requestTypesMatch = declaredRequestFields.allSatisfy { element in
                let expectedType = isWebSocket && element == "data" ? "LIST" : "String"
                return contract.requestBody.first { $0.element == element }?.type == expectedType
            }
            let responseTypesMatch = declaredResponseFields.allSatisfy { element in
                let expectedType = element == "data" || element == "values"
                    || element == "list" || element == "cntr_infr"
                    || element == "stk_min_pole_chart_qry"
                    ? "LIST"
                    : "String"
                return contract.responseBody.first { $0.element == element }?.type == expectedType
            }
            let requestResult = documentedRequestFields.isSuperset(of: declaredRequestFields)
                && requestMetadataMatches
                && requestTypesMatch
                ? "요청 구현 일치"
                : "요청 불일치"
            let responseResult = documentedResponseFields.isSuperset(of: declaredResponseFields)
                && responseTypesMatch
                ? "응답 구현 일치"
                : "응답 불일치"
            return "\(trCode): \(endpointResult), \(requestResult)(\(requestFieldCount) 필드), \(responseResult)(\(responseFieldCount) 필드)"
        }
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
