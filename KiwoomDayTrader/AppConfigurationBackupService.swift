// ============================================================================
// 파일명: AppConfigurationBackupService.swift
// 설명: API 인증 정보(선택 포함), 감시 종목 바스켓, 시스템 환경설정 및 전략 프리셋을 JSON 파일로 백업·복원하는 서비스 모듈
// 변경이력:
// 1. 2026-12-25 23:49, API 인증 정보, 감시 종목 바스켓, 시스템 환경설정 및 전략 프리셋 전체 JSON 백업·복원 구현
// 2. 2026-12-26 22:55, 백업 파일 생성 시 소유자 전용 파일 권한(0600) 적용 및 API 인증키 포함 여부 선택 파라미터 추가
// ============================================================================

import Foundation
import AppKit
import UniformTypeIdentifiers

/// JSON 백업 파일에 저장되는 API 인증 정보 전송 모델
nonisolated struct ApiCredentialsBackupDTO: Codable, Sendable {
    let appKey: String
    let appSecret: String
    let accountNumber: String
    let accountProductCode: String
    let isMockTrading: Bool
}

/// API 인증 정보, 감시 종목 바스켓, 시스템 설정 및 전략 프리셋 전체를 하나로 묶은 JSON 백업 파일 스냅샷 모델
nonisolated struct AppConfigurationBackupSnapshot: Codable, Sendable {
    let exportedAt: Date
    let appVersion: String
    let apiCredentials: ApiCredentialsBackupDTO?
    let watchlist: [String]?
    let systemSettings: SystemRuntimeSettings
    let strategyPresets: [StrategyPreset]
}

/// macOS 파일 대화상자(NSSavePanel / NSOpenPanel)를 통한 전체 설정 JSON 백업·복원 서비스
@MainActor
enum AppConfigurationBackupService {
    /// 현재 API 인증 정보(선택 포함), 감시 종목 바스켓, 시스템 환경설정 및 전략 프리셋을 .json 파일로 내보내는 메서드
    static func exportBackupToFile(
        credentialsDTO: ApiCredentialsBackupDTO?,
        watchlist: [String],
        currentSettings: SystemRuntimeSettings,
        presets: [StrategyPreset],
        includeCredentials: Bool = true
    ) -> Result<URL, Error> {
        let panel = NSSavePanel()
        panel.title = includeCredentials
            ? "전체 설정 백업 저장 (API 키 · 감시종목 · 시스템 설정 · 프리셋)"
            : "일반 설정 백업 저장 (감시종목 · 시스템 설정 · 프리셋)"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        let prefix = includeCredentials ? "KiwoomDayTrader_FullBackup" : "KiwoomDayTrader_ConfigBackup"
        panel.nameFieldStringValue = "\(prefix)_\(formatter.string(from: Date())).json"
        
        guard panel.runModal() == .OK, let targetURL = panel.url else {
            return .failure(NSError(
                domain: "BackupCancelled",
                code: 0,
                userInfo: [NSLocalizedDescriptionKey: "내보내기가 취소되었습니다."]
            ))
        }
        
        do {
            let snapshot = AppConfigurationBackupSnapshot(
                exportedAt: Date(),
                appVersion: "1.0",
                apiCredentials: includeCredentials ? credentialsDTO : nil,
                watchlist: watchlist,
                systemSettings: currentSettings,
                strategyPresets: presets
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let jsonData = try encoder.encode(snapshot)
            try jsonData.write(to: targetURL, options: Data.WritingOptions.atomic)
            
            // 소유자 본인만 읽기/쓰기 가능하도록 POSIX 파일 권한 0600 적용
            try? FileManager.default.setAttributes(
                [.posixPermissions: NSNumber(value: Int16(0o600))],
                ofItemAtPath: targetURL.path
            )
            
            return .success(targetURL)
        } catch {
            return .failure(error)
        }
    }
    
    /// 사용자가 선택한 .json 백업 파일을 읽어 검증한 뒤 스냅샷을 반환하는 메서드
    static func importBackupFromFile() -> Result<AppConfigurationBackupSnapshot, Error> {
        let panel = NSOpenPanel()
        panel.title = "전체 설정 백업 불러오기 (API 키 · 감시종목 · 시스템 설정 · 프리셋)"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        
        guard panel.runModal() == .OK, let sourceURL = panel.url else {
            return .failure(NSError(
                domain: "ImportCancelled",
                code: 0,
                userInfo: [NSLocalizedDescriptionKey: "불러오기가 취소되었습니다."]
            ))
        }
        
        do {
            let data = try Data(contentsOf: sourceURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let snapshot = try decoder.decode(AppConfigurationBackupSnapshot.self, from: data)
            return .success(snapshot)
        } catch {
            return .failure(NSError(
                domain: "BackupDecodeError",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "올바른 백업 JSON 파일 형식이 아닙니다: \(error.localizedDescription)"]
            ))
        }
    }
}
