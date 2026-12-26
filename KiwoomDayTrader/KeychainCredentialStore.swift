// ============================================================================
// 파일명: KeychainCredentialStore.swift
// 생성일시: 2026-12-25 14:31:00
// 설명: macOS Security 프레임워크(Keychain)를 사용하여 API 키와 계좌번호를 암호화하여 저장·조회·삭제하는 구현체 모듈
// ============================================================================

import Foundation
import Security

/// macOS Keychain 기반 API 인증 정보 보안 저장소 구조체
struct KeychainCredentialStore: CredentialStoringProtocol, Sendable {
    private let serviceIdentifier: String
    private let accountIdentifier: String
    
    nonisolated init(
        serviceIdentifier: String = "com.kiwoom.daytrader.credentials",
        accountIdentifier: String = "default_kiwoom_api_account"
    ) {
        self.serviceIdentifier = serviceIdentifier
        self.accountIdentifier = accountIdentifier
    }
    
    /// ApiCredentials 객체를 JSON 직렬화하여 macOS Keychain에 암호화 저장하는 메서드
    nonisolated func saveCredentials(_ credentials: ApiCredentials) throws {
        let data = try JSONEncoder().encode(credentials)
        
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceIdentifier,
            kSecAttrAccount as String: accountIdentifier
        ]
        
        SecItemDelete(query as CFDictionary)
        
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceIdentifier,
            kSecAttrAccount as String: accountIdentifier,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked
        ]
        
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
    
    /// macOS Keychain에서 저장된 인증 데이터를 복호화하여 ApiCredentials 객체로 반환하는 메서드
    nonisolated func loadCredentials() throws -> ApiCredentials {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceIdentifier,
            kSecAttrAccount as String: accountIdentifier,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        
        if status == errSecItemNotFound {
            return .empty
        }
        
        guard status == errSecSuccess, let data = item as? Data else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        
        return try JSONDecoder().decode(ApiCredentials.self, from: data)
    }
    
    /// macOS Keychain에 저장된 인증 항목을 삭제하는 메서드
    nonisolated func deleteCredentials() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceIdentifier,
            kSecAttrAccount as String: accountIdentifier
        ]
        
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}
