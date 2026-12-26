// ============================================================================
// 파일명: ApiSettingsSheetView.swift
// 생성일시: 2026-12-26 10:25:00
// 설명: 모의투자·실전투자 인증 슬롯을 완전히 분리하여 탭 전환 시 미등록 환경은 빈 값으로 초기화하고 각각 독립 저장·전환하는 설정 시트 모듈
// ============================================================================

import SwiftUI

/// 키움 API 인증 정보 및 실전/모의투자 환경 설정 모달 시트 뷰 구조체
struct ApiSettingsSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var container: AppDependencyContainer
    
    @State private var isMockTrading: Bool = true
    @State private var appKey: String = ""
    @State private var appSecret: String = ""
    @State private var accountNumber: String = ""
    @State private var accountProductCode: String = "01"
    @State private var statusMessage: String?
    @State private var isError: Bool = false
    
    private static let mockSlotKey = "com.kiwoomdaytrader.credentials.slot.mock.v1"
    private static let prodSlotKey = "com.kiwoomdaytrader.credentials.slot.prod.v1"
    
    var body: some View {
        let sysSettings = SystemSettingsStore.current
        
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: "key.fill")
                    .scaledFont(size: 18, weight: .bold, scale: fontScale)
                    .foregroundColor(.accentColor)
                Text("키움증권 REST API 인증 및 환경 설정")
                    .scaledFont(size: 16, weight: .bold, scale: fontScale)
                Spacer()
            }
            
            Text("모의투자와 실전투자 인증 정보는 각각 독립된 슬롯으로 분리 보관되며, 활성 인증키는 macOS Keychain에 암호화 저장됩니다.")
                .scaledFont(size: 11, scale: fontScale)
                .foregroundColor(.secondary)
            
            Divider()
            
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("투자 환경 구분")
                        .scaledFont(size: 12, weight: .bold, scale: fontScale)
                    
                    Picker("투자 환경", selection: $isMockTrading) {
                        Text("모의투자 (\(cleanHost(sysSettings.mockRestBaseURL)))").tag(true)
                        Text("실전투자 (\(cleanHost(sysSettings.productionRestBaseURL)))").tag(false)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .onChange(of: isMockTrading) { _, newIsMock in
                        loadSlotCredentials(forMock: newIsMock)
                        statusMessage = nil
                    }
                    
                    if !isMockTrading {
                        Text("주의: 실전투자 모드에서는 실제 계좌 예수금으로 즉시 주문이 체결됩니다.")
                            .scaledFont(size: 11, weight: .medium, scale: fontScale)
                            .foregroundColor(.red)
                    } else {
                        Text("모의투자 전용 App Key, App Secret 및 모의투자 계좌번호(8자리)를 입력해 주세요.")
                            .scaledFont(size: 11, scale: fontScale)
                            .foregroundColor(.secondary)
                    }
                }
                
                VStack(alignment: .leading, spacing: 4) {
                    Text("App Key")
                        .scaledFont(size: 12, weight: .bold, scale: fontScale)
                    SecureField(isMockTrading ? "모의투자용 App Key 입력" : "실전투자용 App Key 입력", text: $appKey)
                        .scaledFont(size: 12, design: .monospaced, scale: fontScale)
                        .textFieldStyle(.roundedBorder)
                }
                
                VStack(alignment: .leading, spacing: 4) {
                    Text("App Secret")
                        .scaledFont(size: 12, weight: .bold, scale: fontScale)
                    SecureField(isMockTrading ? "모의투자용 App Secret 입력" : "실전투자용 App Secret 입력", text: $appSecret)
                        .scaledFont(size: 12, design: .monospaced, scale: fontScale)
                        .textFieldStyle(.roundedBorder)
                }
                
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("계좌번호 (앞 8자리)")
                            .scaledFont(size: 12, weight: .bold, scale: fontScale)
                        TextField(isMockTrading ? "예: 81400286" : "실전 계좌번호 8자리", text: $accountNumber)
                            .scaledFont(size: 12, design: .monospaced, scale: fontScale)
                            .textFieldStyle(.roundedBorder)
                    }
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Text("상품코드 (뒤 2자리)")
                            .scaledFont(size: 12, weight: .bold, scale: fontScale)
                        TextField("01", text: $accountProductCode)
                            .scaledFont(size: 12, design: .monospaced, scale: fontScale)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 90)
                    }
                }
            }
            
            if let message = statusMessage {
                Text(message)
                    .scaledFont(size: 11, weight: .medium, scale: fontScale)
                    .foregroundColor(isError ? .red : .green)
            }
            
            Spacer()
            
            Divider()
            
            HStack {
                Button(isMockTrading ? "모의투자 키 초기화" : "실전투자 키 초기화", role: .destructive) {
                    clearCredentials()
                }
                .scaledFont(size: 12, scale: fontScale)
                .buttonStyle(.bordered)
                
                Spacer()
                
                Button("취소") {
                    dismiss()
                }
                .scaledFont(size: 12, scale: fontScale)
                .buttonStyle(.bordered)
                
                Button("저장 및 적용") {
                    saveAndApplyCredentials()
                }
                .scaledFont(size: 12, weight: .semibold, scale: fontScale)
                .buttonStyle(.borderedProminent)
                .disabled(appKey.isEmpty || appSecret.isEmpty || accountNumber.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 520, height: 470)
        .onAppear {
            loadInitialCredentials()
        }
    }
    /// URL 문자열에서 https:// 프로토콜을 제거해 도메인만 깔끔하게 추출하는 헬퍼 메서드
    private func cleanHost(_ rawURL: String) -> String {
        return rawURL
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    /// 초기 오픈 시 현재 활성 환경의 인증 정보를 불러오고 해당 환경 슬롯에 동기화하는 메서드
    private func loadInitialCredentials() {
        let current = container.currentCredentials
        isMockTrading = current.isMockTrading
        if current.isValid {
            saveSlotCredentials(current)
            appKey = current.appKey
            appSecret = current.appSecret
            accountNumber = current.accountNumber
            accountProductCode = current.accountProductCode.isEmpty ? "01" : current.accountProductCode
        } else {
            loadSlotCredentials(forMock: current.isMockTrading)
        }
    }
    
    /// 모의투자 또는 실전투자 전용 슬롯에서 저장된 인증 정보를 로드하고 미등록 시 빈 필드로 초기화하는 메서드
    private func loadSlotCredentials(forMock: Bool) {
        let key = forMock ? Self.mockSlotKey : Self.prodSlotKey
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode(ApiCredentials.self, from: data),
           saved.isValid {
            appKey = saved.appKey
            appSecret = saved.appSecret
            accountNumber = saved.accountNumber
            accountProductCode = saved.accountProductCode.isEmpty ? "01" : saved.accountProductCode
        } else {
            appKey = ""
            appSecret = ""
            accountNumber = ""
            accountProductCode = "01"
        }
    }
    
    /// 모의투자 또는 실전투자 전용 슬롯에 인증 정보를 보관하는 메서드
    private func saveSlotCredentials(_ credentials: ApiCredentials) {
        let key = credentials.isMockTrading ? Self.mockSlotKey : Self.prodSlotKey
        if let encoded = try? JSONEncoder().encode(credentials) {
            UserDefaults.standard.set(encoded, forKey: key)
        }
    }
    
    /// 입력된 인증 및 투자 환경 정보를 해당 슬롯과 Keychain에 저장하고 의존성 컨테이너를 재조립한 뒤 시트를 닫는 메서드
    private func saveAndApplyCredentials() {
        let newCredentials = ApiCredentials(
            isMockTrading: isMockTrading,
            appKey: appKey.trimmingCharacters(in: .whitespacesAndNewlines),
            appSecret: appSecret.trimmingCharacters(in: .whitespacesAndNewlines),
            accountNumber: accountNumber.trimmingCharacters(in: .whitespacesAndNewlines),
            accountProductCode: accountProductCode.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        
        do {
            saveSlotCredentials(newCredentials)
            try container.applyNewCredentials(newCredentials)
            isError = false
            statusMessage = "\(isMockTrading ? "모의투자" : "실전투자") 인증 정보 저장 및 적용 완료"
            dismiss()
        } catch {
            isError = true
            statusMessage = "저장 실패: \(error.localizedDescription)"
        }
    }
    
    /// 현재 선택된 투자 환경(모의 또는 실전)의 인증 슬롯과 Keychain 정보를 초기화하는 메서드
    private func clearCredentials() {
        let key = isMockTrading ? Self.mockSlotKey : Self.prodSlotKey
        UserDefaults.standard.removeObject(forKey: key)
        appKey = ""
        appSecret = ""
        accountNumber = ""
        accountProductCode = "01"
        
        if container.currentCredentials.isMockTrading == isMockTrading {
            try? container.clearSavedCredentials()
        }
        
        isError = false
        statusMessage = "\(isMockTrading ? "모의투자" : "실전투자") 인증 정보가 초기화되었습니다."
    }
}
