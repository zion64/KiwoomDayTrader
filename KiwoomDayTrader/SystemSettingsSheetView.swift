// ============================================================================
// 파일명: SystemSettingsSheetView.swift
// 설명: 거래소(KRX/NXT/SOR), NXT 프리마켓 옵션, 서버 URL, API 호출기록 로깅 스위치, 휴장일 JSON 열기 및 백업·복원 설정 시트 모듈
// 변경이력:
// 1. 2026-12-26 00:48, 거래소(KRX/NXT/SOR), NXT 프리마켓(08:00~08:50) 옵션, 서버 URL 및 전체 백업·복원 지원
// 2. 2026-12-26 21:58, 'API 호출기록 로깅' 스위치 UI 추가 (조립된 전체 URL 및 요청·응답 시스템 로그 기록 제어)
// 3. 2026-12-27 11:45, 장 운영 스케줄 섹션에 외부 휴장일 데이터(krx_holidays.json)를 Finder에서 바로 열어 편집하는 버튼 추가
// ============================================================================

import SwiftUI
import AppKit

/// 시스템 런타임 환경설정 모달 시트 뷰 구조체
struct SystemSettingsSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appFontScale) private var fontScale
    
    @ObservedObject var container: AppDependencyContainer
    @ObservedObject var viewModel: TradingDashboardViewModel
    let onSettingsSaved: (() -> Void)?
    
    @State private var settings: SystemRuntimeSettings = SystemSettingsStore.current
    @State private var statusMessage: String?
    @State private var isErrorMessage: Bool = false
    
    init(
        container: AppDependencyContainer,
        viewModel: TradingDashboardViewModel,
        onSettingsSaved: (() -> Void)? = nil
    ) {
        self.container = container
        self.viewModel = viewModel
        self.onSettingsSaved = onSettingsSaved
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("시스템 환경설정 (거래소 · NXT 프리마켓 · 서버 URL · 장 운영 시각)")
                    .scaledFont(size: 16, weight: .bold, scale: fontScale)
                Spacer()
                Button("기본값 복원") {
                    SystemSettingsStore.resetToDefault()
                    settings = .default
                    isErrorMessage = false
                    statusMessage = "모든 항목이 초기 기본값으로 복원되었습니다."
                }
                .scaledFont(size: 11, scale: fontScale)
                .buttonStyle(.bordered)
            }
            
            Divider()
            
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    exchangeSection
                    Divider()
                    serverUrlSection
                    Divider()
                    endpointSection
                    Divider()
                    costAndScheduleSection
                }
                .padding(.trailing, 8)
            }
            
            if let msg = statusMessage {
                Text(msg)
                    .scaledFont(size: 12, weight: .medium, scale: fontScale)
                    .foregroundColor(isErrorMessage ? .red : .green)
            }
            
            Divider()
            
            HStack(spacing: 8) {
                Button {
                    handleExportJSON()
                } label: {
                    Label("전체 백업 내보내기 (API키·종목 포함)", systemImage: "square.and.arrow.up")
                        .scaledFont(size: 12, weight: .medium, scale: fontScale)
                }
                .buttonStyle(.bordered)
                
                Button {
                    handleImportJSON()
                } label: {
                    Label("백업 불러오기", systemImage: "square.and.arrow.down")
                        .scaledFont(size: 12, weight: .medium, scale: fontScale)
                }
                .buttonStyle(.bordered)
                
                Spacer()
                
                Button("취소") {
                    dismiss()
                }
                .buttonStyle(.bordered)
                
                Button("설정 저장 및 즉시 적용") {
                    SystemSettingsStore.save(settings)
                    onSettingsSaved?()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 680, height: 700)
    }
    private var exchangeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("0. 대상 거래소 구분 및 NXT 프리마켓(08:00~08:50) 설정")
                .scaledFont(size: 13, weight: .bold, scale: fontScale)
            
            Picker("거래소 선택", selection: $settings.exchangeOption) {
                ForEach(TradingExchangeOption.allCases) { option in
                    Text(option.displayName).tag(option)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            
            Text(exchangeDescription(settings.exchangeOption))
                .scaledFont(size: 11, scale: fontScale)
                .foregroundColor(.secondary)
            
            if settings.exchangeOption == .nxt {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $settings.enableNXTPreMarket) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("NXT 프리마켓 (08:00 ~ 08:50) 자동매매 허용")
                                .scaledFont(size: 12, weight: .semibold, scale: fontScale)
                            Text("08:00~08:50 구간에는 시장가 대신 최우선 호가 기반 지정가(trde_tp: 0)로 자동 주문합니다.")
                                .scaledFont(size: 10, scale: fontScale)
                                .foregroundColor(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                    
                    if settings.enableNXTPreMarket {
                        Toggle(isOn: $settings.autoLiquidateNXTPreMarket) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("프리마켓 종료 전(08:48) 보유 물량 자동 일괄 청산")
                                    .scaledFont(size: 12, weight: .semibold, scale: fontScale)
                                Text("끄면 08:50 프리마켓 종료 후에도 보유 잔량을 유지한 채 09:00 정규장으로 이어갑니다.")
                                    .scaledFont(size: 10, scale: fontScale)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .toggleStyle(.switch)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            }
        }
    }
    
    private func exchangeDescription(_ option: TradingExchangeOption) -> String {
        switch option {
        case .krx:
            return "한국거래소(KRX) 단일 시장 기준으로 시세 조회, 계좌 평가 및 주문을 실행합니다."
        case .nxt:
            return "대체거래소 넥스트레이드(NXT) 전용 시장(_NX 시세 및 NXT 주문)으로 실행합니다. (실전투자 계좌 전용)"
        case .sor:
            return "스마트 최선집행(SOR): 계좌·시세는 KRX 기준을 사용하고, 매수·매도 주문은 유리한 시장으로 자동 배분합니다."
        }
    }
    
    private var serverUrlSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("1. 키움 API 서버 도메인 및 WebSocket URL")
                .scaledFont(size: 13, weight: .bold, scale: fontScale)
            
            labeledTextField(title: "실전 REST Base URL", text: $settings.productionRestBaseURL)
            labeledTextField(title: "모의 REST Base URL", text: $settings.mockRestBaseURL)
            labeledTextField(title: "실전 WebSocket URL", text: $settings.productionWebSocketURL)
            labeledTextField(title: "모의 WebSocket URL", text: $settings.mockWebSocketURL)
        }
    }
    
    private var endpointSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("2. REST API 세부 엔드포인트 경로 및 호출 로깅")
                .scaledFont(size: 13, weight: .bold, scale: fontScale)
            
            labeledTextField(title: "토큰 발급 (au10001)", text: $settings.tokenEndpoint)
            labeledTextField(title: "주식 주문 (kt10000/1)", text: $settings.orderEndpoint)
            labeledTextField(title: "계좌 잔고 (kt00004)", text: $settings.accountEndpoint)
            labeledTextField(title: "분봉 차트 (ka10080)", text: $settings.chartEndpoint)
            labeledTextField(title: "종목 정보 (ka10001/99)", text: $settings.stockInfoEndpoint)
            
            Toggle(isOn: $settings.enableApiCallLogging) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("API 호출기록 로깅")
                        .scaledFont(size: 12, weight: .semibold, scale: fontScale)
                    Text("활성화 시 REST API 호출에 사용된 전체 URL(baseURL + endpoint)과 요청·응답 내역을 실시간 시스템 로그에 기록합니다.")
                        .scaledFont(size: 10, scale: fontScale)
                        .foregroundColor(.secondary)
                }
            }
            .toggleStyle(.switch)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }
    private var costAndScheduleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("3. 거래비용(수수료·세금) 및 장 운영 스케줄")
                    .scaledFont(size: 13, weight: .bold, scale: fontScale)
                Spacer()
                Button {
                    revealHolidayJsonInFinder()
                } label: {
                    Label("휴장일 JSON 파일 열기", systemImage: "calendar.badge.clock")
                        .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("외부 휴장일 데이터 파일(krx_holidays.json)을 Finder에서 열어 편집합니다.")
            }
            
            HStack {
                Text("왕복 거래비용률 (수수료+세금, %):")
                    .scaledFont(size: 12, scale: fontScale)
                Spacer()
                TextField("0.20", value: $settings.roundTripCostPercent, format: .number)
                    .scaledFont(size: 12, design: .monospaced, scale: fontScale)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 90)
                    .multilineTextAlignment(.trailing)
            }
            
            timePickerRow(title: "정규장 시작 시각 (KST)", hour: $settings.marketOpenHour, minute: $settings.marketOpenMinute)
            timePickerRow(title: "장 마감 전 자동 일괄 청산 시각", hour: $settings.autoLiquidateHour, minute: $settings.autoLiquidateMinute)
            timePickerRow(title: "정규장 종료 시각 (KST)", hour: $settings.marketCloseHour, minute: $settings.marketCloseMinute)
        }
    }
    
    /// krx_holidays.json 파일이 없으면 초기 템플릿을 생성한 뒤 Finder 창에서 해당 파일을 선택해 열어주는 헬퍼 메서드
    private func revealHolidayJsonInFinder() {
        _ = KRXMarketHolidayCalendar.holidayDescription(for: Date())
        let fileURL = KRXMarketHolidayCalendar.externalHolidayFileURL()
        if FileManager.default.fileExists(atPath: fileURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
        } else {
            NSWorkspace.shared.open(fileURL.deletingLastPathComponent())
        }
    }
    
    private func handleExportJSON() {
        let creds = container.currentCredentials
        let dto: ApiCredentialsBackupDTO? = creds.isValid
            ? ApiCredentialsBackupDTO(
                appKey: creds.appKey,
                appSecret: creds.appSecret,
                accountNumber: creds.accountNumber,
                accountProductCode: creds.accountProductCode,
                isMockTrading: creds.isMockTrading
            )
            : nil
        
        let result = AppConfigurationBackupService.exportBackupToFile(
            credentialsDTO: dto,
            watchlist: viewModel.watchlist,
            currentSettings: settings,
            presets: viewModel.savedPresets
        )
        switch result {
        case .success(let url):
            isErrorMessage = false
            let apiIncludedText = dto != nil ? "API키 포함" : "API키 미설정"
            statusMessage = "전체 백업 완료: \(url.lastPathComponent) (\(apiIncludedText) · \(viewModel.watchlist.count)종목 · \(viewModel.savedPresets.count)개 프리셋)"
        case .failure(let err):
            if (err as NSError).domain != "BackupCancelled" {
                isErrorMessage = true
                statusMessage = "백업 저장 실패: \(err.localizedDescription)"
            }
        }
    }
    
    private func handleImportJSON() {
        let result = AppConfigurationBackupService.importBackupFromFile()
        switch result {
        case .success(let snapshot):
            self.settings = snapshot.systemSettings
            SystemSettingsStore.save(snapshot.systemSettings)
            
            viewModel.restorePresetsFromBackup(snapshot.strategyPresets, restoredWatchlist: snapshot.watchlist)
            
            if let dto = snapshot.apiCredentials, !dto.appKey.isEmpty, !dto.appSecret.isEmpty {
                let restoredCreds = ApiCredentials(
                    isMockTrading: dto.isMockTrading,
                    appKey: dto.appKey,
                    appSecret: dto.appSecret,
                    accountNumber: dto.accountNumber,
                    accountProductCode: dto.accountProductCode
                )
                do {
                    try container.applyNewCredentials(restoredCreds)
                    onSettingsSaved?()
                    isErrorMessage = false
                    statusMessage = "전체 백업 복원 완료 (API 인증키 · 감시종목 · \(snapshot.strategyPresets.count)개 프리셋 적용됨)"
                } catch {
                    isErrorMessage = true
                    statusMessage = "API 키 Keychain 복원 실패: \(error.localizedDescription)"
                }
            } else {
                onSettingsSaved?()
                isErrorMessage = false
                statusMessage = "백업 복원 완료 (감시종목 · \(snapshot.strategyPresets.count)개 프리셋 및 시스템 설정 적용됨)"
            }
        case .failure(let err):
            if (err as NSError).domain != "ImportCancelled" {
                isErrorMessage = true
                statusMessage = err.localizedDescription
            }
        }
    }
    
    private func labeledTextField(title: String, text: Binding<String>) -> some View {
        HStack {
            Text(title)
                .scaledFont(size: 12, scale: fontScale)
                .frame(width: 170, alignment: .leading)
            TextField("", text: text)
                .scaledFont(size: 12, design: .monospaced, scale: fontScale)
                .textFieldStyle(.roundedBorder)
        }
    }
    
    private func timePickerRow(title: String, hour: Binding<Int>, minute: Binding<Int>) -> some View {
        HStack {
            Text(title)
                .scaledFont(size: 12, scale: fontScale)
            Spacer()
            Stepper("\(hour.wrappedValue)시", value: hour, in: 0...23)
                .scaledFont(size: 12, design: .monospaced, scale: fontScale)
            Stepper("\(minute.wrappedValue)분", value: minute, in: 0...59)
                .scaledFont(size: 12, design: .monospaced, scale: fontScale)
        }
    }
}
