// [SystemSettingsSheetView.swift - 블럭 1/8]
// ============================================================================
// 파일명: SystemSettingsSheetView.swift
// 설명: 5개 기능별 탭(거래소·NXT / 키움 API 서버·동적 1:N 엔드포인트:TR 관리 / 청산정책·휴장일 / 거래비용 / 백업·복원) 설정 시트 모듈
// 변경이력:
// 1. 2026-12-26 00:48, 거래소(KRX/NXT/SOR), NXT 프리마켓(08:00~08:50) 옵션, 서버 URL 및 전체 백업·복원 지원
// 2. 2026-12-26 21:58, 'API 호출기록 로깅' 스위치 UI 추가 (조립된 전체 URL 및 요청·응답 시스템 로그 기록 제어)
// 3. 2026-12-27 12:05, SwiftData 기반 KRXHolidayManagerSheetView 연동으로 앱 내에서 휴장일 직접 등록·수정·삭제 지원
// 4. 2026-12-27 12:25, 한국천문연구원 특일 정보 OpenAPI 엔드포인트 URL 및 인증키 입력 UI 추가
// 5. 2026-12-27 12:55, 천문연구원 인증키 변경 즉시 Keychain 영구 저장 연동(재빌드 및 취소 클릭 시에도 인증키 영구 보존)
// 6. 2026-12-27 13:10, 천문연구원 특일 API 조회 대상 연도(solYear) 사용자 입력 필드 및 현재 연도 기본 세팅 추가
// 7. 2026-12-27 13:45, 세로 나열형을 4개 그룹별 탭 UI로 분할 개편
// 8. 2026-12-27 13:48, '장 운영 · 휴장일' 탭에서 거래비용(수수료·세금)을 별도의 '거래비용' 탭으로 분리 개편
// 9. 2026-12-27 13:58, macOS .sheet NSWindow에 .resizable 스타일 마스크를 직접 부여하는 ResizableSheetWindowAccessor 적용
// 10. 2026-12-27 15:30, NXT 애프터마켓(15:40~20:00) 설정 스위치 및 KRX / NXT(메이커 지정가 vs 테이커 시장가) 별도 왕복 거래비용률 입력 UI 추가
// 11. 2026-12-29 18:53, 거래소 개장·마감 시각은 키움 WebSocket 0s(장시작시간) 실시간 스트림으로 자동 동기화하고 설정 UI에는 사용자 청산 정책만 유지
// 12. 2026-12-31 17:24, 고정 5개 엔드포인트 필드를 KiwoomEndpoints.json 기반 1:N(엔드포인트:TR, 단일 TR 유일 소속 보장) 동적 레코드 추가·수정·삭제 UI로 개편
// 13. 2027-01-01 11:46, 공식 API 명세 변경 감시 상태·변경 TR·수동 확인 UI 추가
// 14. 2027-01-02 12:42, Copilot, 일반 진단 로그 최소 수준 선택 추가
// 15. 2027-01-02 19:14, Copilot, 공식 명세 변경 및 누락 TR을 REST와 WebSocket으로 구분 표시
// ============================================================================

import SwiftUI
import AppKit

/// macOS 모달 시트(NSWindow)의 테두리 드래그 크기 조절(.resizable)을 활성화하는 AppKit 브릿지 뷰
struct ResizableSheetWindowAccessor: NSViewRepresentable {
    var minSize: NSSize = NSSize(width: 720, height: 580)
    
    func makeNSView(context: Context) -> NSView {
        let view = WindowResizableHookView()
        view.minSize = minSize
        return view
    }
    
    func updateNSView(_ nsView: NSView, context: Context) {
        if let hook = nsView as? WindowResizableHookView {
            hook.minSize = minSize
            hook.applyResizableMask()
        }
    }
    
    private final class WindowResizableHookView: NSView {
        var minSize: NSSize = NSSize(width: 720, height: 580)
        
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyResizableMask()
        }
        
        func applyResizableMask() {
            DispatchQueue.main.async { [weak self] in
                guard let self = self, let win = self.window else { return }
                if !win.styleMask.contains(.resizable) {
                    win.styleMask.insert(.resizable)
                }
                win.minSize = self.minSize
            }
        }
    }
}

/// 시스템 환경설정 5대 그룹 탭 열거형
private enum SystemSettingsTab: String, CaseIterable, Identifiable {
    case exchange = "거래소 · NXT"
    case kiwoomApi = "키움 API 서버"
    case scheduleAndHoliday = "청산정책 · 휴장일"
    case tradingCost = "거래비용"
    case backupAndRestore = "백업 · 복원"
    
    var id: String { rawValue }
    
    var symbolIcon: String {
        switch self {
        case .exchange: return "building.columns"
        case .kiwoomApi: return "network"
        case .scheduleAndHoliday: return "calendar.badge.clock"
        case .tradingCost: return "wonsign.circle"
        case .backupAndRestore: return "externaldrive.badge.timemachine"
        }
    }
}
// [SystemSettingsSheetView.swift - 블럭 2/8]
/// 시스템 런타임 환경설정 모달 시트 뷰 구조체
struct SystemSettingsSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appFontScale) private var fontScale
    
    @ObservedObject var container: AppDependencyContainer
    @ObservedObject var viewModel: TradingDashboardViewModel
    @ObservedObject private var apiSpecMonitor: KiwoomAPISpecMonitor
    let onSettingsSaved: (() -> Void)?
    
    @State private var selectedTab: SystemSettingsTab = .exchange
    @State private var settings: SystemRuntimeSettings = SystemSettingsStore.current
    @State private var endpointRecords: [KiwoomEndpointRecord] = KiwoomEndpointStore.loadRecords()
    @State private var newEndpointCategory: String = ""
    @State private var newEndpointPath: String = ""
    @State private var newEndpointTRsText: String = ""
    @State private var newTRInputByEndpointID: [UUID: String] = .init()
    @State private var statusMessage: String?
    @State private var isErrorMessage: Bool = false
    @State private var showHolidayManagerSheet: Bool = false
    
    init(
        container: AppDependencyContainer,
        viewModel: TradingDashboardViewModel,
        onSettingsSaved: (() -> Void)? = nil
    ) {
        self.container = container
        self.viewModel = viewModel
        self.apiSpecMonitor = container.apiSpecMonitor
        self.onSettingsSaved = onSettingsSaved
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "gearshape.2.fill")
                        .scaledFont(size: 16, weight: .bold, scale: fontScale)
                        .foregroundColor(.accentColor)
                    Text("시스템 환경설정")
                        .scaledFont(size: 16, weight: .bold, scale: fontScale)
                }
                
                Spacer()
                
                Button("기본값 복원") {
                    SystemSettingsStore.resetToDefault()
                    settings = .default
                    endpointRecords = KiwoomEndpointStore.loadRecords()
                    Task {
                        await container.applyCurrentRateLimitSettings()
                    }
                    isErrorMessage = false
                    statusMessage = "모든 항목 및 KiwoomEndpoints.json이 초기 기본값으로 복원되었습니다."
                }
                .scaledFont(size: 11, scale: fontScale)
                .buttonStyle(.bordered)
            }
            
            Picker("설정 그룹 선택", selection: $selectedTab) {
                ForEach(SystemSettingsTab.allCases) { tab in
                    Label(tab.rawValue, systemImage: tab.symbolIcon)
                        .tag(tab)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            
            Divider()
            
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch selectedTab {
                    case .exchange:
                        exchangeSection
                    case .kiwoomApi:
                        apiSpecMonitorSection
                        Divider()
                        diagnosticLoggingSection
                        Divider()
                        serverUrlSection
                        Divider()
                        restRateLimitSection
                        Divider()
                        endpointSection
                    case .scheduleAndHoliday:
                        scheduleAndHolidaySection
                    case .tradingCost:
                        tradingCostSection
                    case .backupAndRestore:
                        backupAndRestoreSection
                    }
                }
                .padding(.trailing, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            
            if let msg = statusMessage {
                Text(msg)
                    .scaledFont(size: 12, weight: .medium, scale: fontScale)
                    .foregroundColor(isErrorMessage ? .red : .green)
            }
            
            Divider()
            
            HStack(spacing: 10) {
                Text("창 테두리 또는 우측 하단 모서리를 드래그하여 크기를 조절할 수 있습니다.")
                    .scaledFont(size: 10.5, scale: fontScale)
                    .foregroundColor(.secondary)
                
                Spacer()
                
                Button("취소") {
                    dismiss()
                }
                .buttonStyle(.bordered)
                
                Button("설정 저장 및 즉시 적용") {
                    switch KiwoomEndpointStore.saveRecords(endpointRecords) {
                    case .success(let savedEndpoints):
                        endpointRecords = savedEndpoints
                        settings = settings.normalizedRateLimitSettings()
                        SystemSettingsStore.save(settings)
                        Task {
                            await container.applyCurrentRateLimitSettings()
                        }
                        Task {
                            await KRXHolidayStore.shared.syncFromKasiOpenApiIfNeeded(force: false)
                        }
                        onSettingsSaved?()
                        dismiss()
                    case .failure(let err):
                        isErrorMessage = true
                        statusMessage = err.localizedDescription
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(
            minWidth: 780,
            idealWidth: 920,
            maxWidth: .infinity,
            minHeight: 660,
            idealHeight: 780,
            maxHeight: .infinity
        )
        .background(ResizableSheetWindowAccessor(minSize: NSSize(width: 780, height: 660)))
        .onAppear {
            self.settings = SystemSettingsStore.current
            self.endpointRecords = KiwoomEndpointStore.loadRecords()
        }
        .sheet(isPresented: $showHolidayManagerSheet) {
            KRXHolidayManagerSheetView()
                .environment(\.appFontScale, fontScale)
        }
    }
    // [SystemSettingsSheetView.swift - 블럭 3/8]
    /// 대상 거래소(KRX/NXT/SOR) 및 NXT 프리·애프터마켓 참여·청산 옵션을 설정하는 섹션 뷰
    private var exchangeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("대상 거래소 구분 및 NXT 프리마켓 · 애프터마켓 참여 설정")
                .scaledFont(size: 14, weight: .bold, scale: fontScale)
            
            Picker("거래소 선택", selection: $settings.exchangeOption) {
                ForEach(TradingExchangeOption.allCases) { option in
                    Text(option.displayName).tag(option)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            
            Text(exchangeDescription(settings.exchangeOption))
                .scaledFont(size: 11.5, scale: fontScale)
                .foregroundColor(.secondary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            
            if settings.exchangeOption == .nxt || settings.exchangeOption == .sor {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: $settings.enableNXTPreMarket) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("NXT 프리마켓 (08:00 ~ 08:50 · WebSocket 0s 'P'/'Q' 연동) 자동매매 허용")
                                .scaledFont(size: 12.5, weight: .semibold, scale: fontScale)
                            Text("프리마켓 구간에는 시장가 대신 최우선 호가 기반 지정가(trde_tp: 0)로 자동 주문합니다.")
                                .scaledFont(size: 10.5, scale: fontScale)
                                .foregroundColor(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                    
                    if settings.enableNXTPreMarket {
                        Toggle(isOn: $settings.autoLiquidateNXTPreMarket) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("프리마켓 종료 전(08:48) 보유 물량 자동 일괄 청산")
                                    .scaledFont(size: 12.5, weight: .semibold, scale: fontScale)
                                Text("끄면 프리마켓 종료 후에도 보유 잔량을 유지한 채 09:00 정규장으로 이어갑니다.")
                                    .scaledFont(size: 10.5, scale: fontScale)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .toggleStyle(.switch)
                    }
                    
                    Divider()
                    
                    Toggle(isOn: $settings.enableNXTAfterMarket) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("NXT 애프터마켓 (15:40 ~ 20:00 · WebSocket 0s 'a'/'g'/'U'/'V' 연동) 자동매매 허용")
                                .scaledFont(size: 12.5, weight: .semibold, scale: fontScale)
                            Text("애프터마켓 구간에는 지정가(trde_tp: 0)로 자동 주문하며 KRX와 동일한 수수료 체계가 적용됩니다.")
                                .scaledFont(size: 10.5, scale: fontScale)
                                .foregroundColor(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                    
                    if settings.enableNXTAfterMarket {
                        Toggle(isOn: $settings.autoLiquidateNXTAfterMarket) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("애프터마켓 종료 전(19:58) 보유 물량 자동 일괄 청산")
                                    .scaledFont(size: 12.5, weight: .semibold, scale: fontScale)
                                Text("장 종료 직전 보유 잔량을 일괄 청산해 오버나잇 갭 리스크를 차단합니다.")
                                    .scaledFont(size: 10.5, scale: fontScale)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .toggleStyle(.switch)
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            }
        }
    }
    
    /// 거래소 열거형에 대응하는 설명 문구를 반환하는 헬퍼 메서드
    private func exchangeDescription(_ option: TradingExchangeOption) -> String {
        switch option {
        case .krx:
            return "한국거래소(KRX) 단일 시장 기준으로 시세 조회, 계좌 평가 및 주문을 실행합니다."
        case .nxt:
            return "대체거래소 넥스트레이드(NXT) 전용 시장(_NX 시세 및 NXT 주문)으로 실행합니다. (유관기관 제비용 20~40% 절감)"
        case .sor:
            return "스마트 최선집행(SOR): 계좌·시세는 통합(_AL) 기준을 사용하고, 매수·매도 주문은 유리한 시장으로 자동 배분합니다."
        }
    }
    // [SystemSettingsSheetView.swift - 블럭 4/8]
    private var diagnosticLoggingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("일반 진단 로그")
                .scaledFont(size: 14, weight: .bold, scale: fontScale)
            Picker("최소 로그 수준", selection: $settings.diagnosticLogLevel) {
                ForEach(DiagnosticLogLevel.allCases) { level in
                    Text(level.rawValue).tag(level)
                }
            }
            Text("선택한 수준 이상을 기록합니다. 필수 감사 기록에는 적용되지 않습니다.")
                .scaledFont(size: 11, scale: fontScale)
                .foregroundColor(.secondary)
        }
    }

    /// 실전·모의 REST 및 WebSocket 서버 도메인 URL 설정 섹션 뷰
    private var serverUrlSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("키움 API 서버 도메인 및 WebSocket URL")
                .scaledFont(size: 14, weight: .bold, scale: fontScale)
            
            VStack(spacing: 8) {
                labeledTextField(title: "실전 REST Base URL", text: $settings.productionRestBaseURL)
                labeledTextField(title: "모의 REST Base URL", text: $settings.mockRestBaseURL)
                labeledTextField(title: "실전 WebSocket URL", text: $settings.productionWebSocketURL)
                labeledTextField(title: "모의 WebSocket URL", text: $settings.mockWebSocketURL)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }

    /// 모의·실전 REST 초당 요청 상한을 각각 설정하는 섹션 뷰
    private var restRateLimitSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("REST API 초당 호출 제한")
                .scaledFont(size: 14, weight: .bold, scale: fontScale)

            Text("키움 API의 현재 공지 제한에 맞춰 환경별 초당 최대 호출 수를 설정합니다. 기본값은 모의 1회/초, 실전 5회/초이며 변경은 즉시 적용됩니다.")
                .scaledFont(size: 11, scale: fontScale)
                .foregroundColor(.secondary)

            VStack(spacing: 8) {
                rateLimitInputRow(
                    title: "모의투자",
                    value: $settings.mockRestRequestsPerSecond
                )
                rateLimitInputRow(
                    title: "실전투자",
                    value: $settings.productionRestRequestsPerSecond
                )
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }

    private func rateLimitInputRow(title: String, value: Binding<Int>) -> some View {
        HStack {
            Text(title)
                .scaledFont(size: 12, weight: .medium, scale: fontScale)
            Spacer()
            TextField("초당 호출 수", value: value, format: .number)
                .scaledFont(size: 12, design: .monospaced, scale: fontScale)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 100)
            Text("회/초")
                .scaledFont(size: 11, scale: fontScale)
                .foregroundColor(.secondary)
        }
    }

    /// 공식 GitHub API 명세 변경 감시 상태와 앱 사용 TR의 변경 알림을 표시하는 섹션 뷰
    private var apiSpecMonitorSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("공식 API 명세 변경 감시")
                        .scaledFont(size: 14, weight: .bold, scale: fontScale)
                    Text(apiSpecMonitor.statusMessage)
                        .scaledFont(size: 11, scale: fontScale)
                        .foregroundColor(apiSpecMonitor.checkError == nil ? .secondary : .red)
                }

                Spacer()

                Button {
                    Task { await apiSpecMonitor.checkNow() }
                } label: {
                    if apiSpecMonitor.isChecking {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("지금 확인", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(apiSpecMonitor.isChecking)
            }

            if let lastCheckedAt = apiSpecMonitor.lastCheckedAt {
                Text("마지막 확인: \(lastCheckedAt.formatted(date: .numeric, time: .shortened))")
                    .scaledFont(size: 10.5, scale: fontScale)
                    .foregroundColor(.secondary)
            }

            if !apiSpecMonitor.changedRESTTRCodes.isEmpty {
                Text("변경된 REST TR: \(apiSpecMonitor.changedRESTTRCodes.joined(separator: ", "))")
                    .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                    .foregroundColor(.orange)
            }

            if !apiSpecMonitor.changedWebSocketTRCodes.isEmpty {
                Text("변경된 WebSocket TR: \(apiSpecMonitor.changedWebSocketTRCodes.joined(separator: ", "))")
                    .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                    .foregroundColor(.orange)
            }

            if !apiSpecMonitor.missingRESTTRCodes.isEmpty {
                Text("공식 명세에서 찾지 못한 REST TR: \(apiSpecMonitor.missingRESTTRCodes.joined(separator: ", "))")
                    .scaledFont(size: 10.5, scale: fontScale)
                    .foregroundColor(.orange)
            }

            if !apiSpecMonitor.missingWebSocketTRCodes.isEmpty {
                Text("공식 명세에서 찾지 못한 WebSocket TR: \(apiSpecMonitor.missingWebSocketTRCodes.joined(separator: ", "))")
                    .scaledFont(size: 10.5, scale: fontScale)
                    .foregroundColor(.orange)
            }

            HStack(spacing: 12) {
                Link("공식 명세 파일 열기", destination: KiwoomAPISpecMonitor.officialSpecURL)
                    .scaledFont(size: 10.5, scale: fontScale)

                if apiSpecMonitor.isUpdatePending {
                    Button("변경 알림 확인") {
                        apiSpecMonitor.markUpdatesReviewed()
                    }
                    .buttonStyle(.link)
                    .scaledFont(size: 10.5, scale: fontScale)
                }
            }

            Text("요청·응답 필드와 타입을 비교합니다. 변경 사항은 알림만 제공하며 앱 설정이나 매매 로직을 자동 수정하지 않습니다.")
                .scaledFont(size: 10, scale: fontScale)
                .foregroundColor(.secondary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
    }
    
    /// JSON 파일(KiwoomEndpoints.json) 기반 1:N(엔드포인트:TR, 단일 TR 유일 소속) 동적 레코드 관리 섹션 뷰
    private var endpointSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("REST API 엔드포인트 · TR 매핑 관리 (1:N · KiwoomEndpoints.json)")
                        .scaledFont(size: 14, weight: .bold, scale: fontScale)
                    Text("하나의 엔드포인트는 여러 TR을 가질 수 있으며, 하나의 TR은 오직 하나의 엔드포인트에만 소속됩니다.")
                        .scaledFont(size: 10.5, scale: fontScale)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([KiwoomEndpointStore.jsonFileURL])
                } label: {
                    Label("JSON 파일 보기", systemImage: "doc.text")
                        .scaledFont(size: 11, weight: .medium, scale: fontScale)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            
            VStack(spacing: 10) {
                ForEach($endpointRecords) { $record in
                    endpointRecordCard(record: $record)
                }
            }
            
            VStack(alignment: .leading, spacing: 8) {
                Text("새 엔드포인트 추가")
                    .scaledFont(size: 12, weight: .bold, scale: fontScale)
                HStack(spacing: 8) {
                    TextField("카테고리명 (예: 순위정보)", text: $newEndpointCategory)
                        .scaledFont(size: 11.5, scale: fontScale)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 155)
                    TextField("경로 (예: /api/dostk/rkinfo)", text: $newEndpointPath)
                        .scaledFont(size: 11.5, design: .monospaced, scale: fontScale)
                        .textFieldStyle(.roundedBorder)
                    TextField("초기 TR (쉼표 구분, 예: ka00190, ka00198)", text: $newEndpointTRsText)
                        .scaledFont(size: 11.5, design: .monospaced, scale: fontScale)
                        .textFieldStyle(.roundedBorder)
                    Button("추가") {
                        addNewEndpointRecord()
                    }
                    .scaledFont(size: 11.5, weight: .semibold, scale: fontScale)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }
    // [SystemSettingsSheetView.swift - 블럭 5/8]
    /// 개별 엔드포인트 레코드 카드(카테고리명·경로 편집, 레코드 삭제, 소속 TR 태그 추가/삭제) 뷰
    private func endpointRecordCard(record: Binding<KiwoomEndpointRecord>) -> some View {
        let recID = record.wrappedValue.id
        let trInputBinding = Binding<String>(
            get: { newTRInputByEndpointID[recID] ?? "" },
            set: { newTRInputByEndpointID[recID] = $0 }
        )
        
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("카테고리명", text: record.categoryName)
                    .scaledFont(size: 12, weight: .bold, scale: fontScale)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
                
                TextField("경로 (/api/...)", text: record.path)
                    .scaledFont(size: 12, design: .monospaced, scale: fontScale)
                    .textFieldStyle(.roundedBorder)
                
                Button(role: .destructive) {
                    endpointRecords.removeAll { $0.id == recID }
                    newTRInputByEndpointID.removeValue(forKey: recID)
                } label: {
                    Image(systemName: "trash")
                        .scaledFont(size: 11, scale: fontScale)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("이 엔드포인트 레코드 삭제")
            }
            
            HStack(spacing: 6) {
                Text("소속 TR:")
                    .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                    .foregroundColor(.secondary)
                
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(record.wrappedValue.trCodes, id: \.self) { trCode in
                            HStack(spacing: 4) {
                                Text(trCode)
                                    .scaledFont(size: 11, weight: .semibold, design: .monospaced, scale: fontScale)
                                Button {
                                    record.wrappedValue.trCodes.removeAll { $0 == trCode }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .scaledFont(size: 10, scale: fontScale)
                                        .foregroundColor(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                        }
                    }
                }
                
                TextField("TR 추가 (예: ka10004)", text: trInputBinding)
                    .scaledFont(size: 11, design: .monospaced, scale: fontScale)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 145)
                    .onSubmit {
                        appendTRCode(to: recID)
                    }
                
                Button("TR 추가") {
                    appendTRCode(to: recID)
                }
                .scaledFont(size: 10.5, weight: .semibold, scale: fontScale)
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
    }
    
    /// 특정 엔드포인트에 새 TR 코드를 추가하면서 전체 레코드 내 1:N 유일 소속 규칙을 검증하는 헬퍼 메서드
    private func appendTRCode(to endpointID: UUID) {
        let raw = (newTRInputByEndpointID[endpointID] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !raw.isEmpty else { return }
        if let owner = endpointRecords.first(where: { $0.trCodes.contains(raw) }) {
            isErrorMessage = true
            statusMessage = "중복 TR 차단: '\(raw)' 코드는 이미 '[\(owner.categoryName)]' 엔드포인트에 소속되어 있습니다."
            return
        }
        guard let idx = endpointRecords.firstIndex(where: { $0.id == endpointID }) else { return }
        endpointRecords[idx].trCodes.append(raw)
        newTRInputByEndpointID[endpointID] = ""
        isErrorMessage = false
        statusMessage = "'\(raw)' TR이 '[\(endpointRecords[idx].categoryName)]' 엔드포인트에 추가되었습니다."
    }
    
    /// 새 엔드포인트 레코드를 추가하면서 카테고리명·경로·TR 유일 소속 규칙을 검증하는 헬퍼 메서드
    private func addNewEndpointRecord() {
        let cat = newEndpointCategory.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPath = newEndpointPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cat.isEmpty, !rawPath.isEmpty else {
            isErrorMessage = true
            statusMessage = "새 엔드포인트의 카테고리명과 경로를 모두 입력해 주세요."
            return
        }
        let path = rawPath.hasPrefix("/") ? rawPath : "/" + rawPath
        let parsedTRs = KiwoomEndpointRecord.normalizeTRList(newEndpointTRsText.components(separatedBy: ","))
        for tr in parsedTRs {
            if let owner = endpointRecords.first(where: { $0.trCodes.contains(tr) }) {
                isErrorMessage = true
                statusMessage = "중복 TR 차단: '\(tr)' 코드는 이미 '[\(owner.categoryName)]' 엔드포인트에 소속되어 있습니다."
                return
            }
        }
        endpointRecords.append(KiwoomEndpointRecord(categoryName: cat, path: path, trCodes: parsedTRs))
        newEndpointCategory = ""
        newEndpointPath = ""
        newEndpointTRsText = ""
        isErrorMessage = false
        statusMessage = "새 엔드포인트 '[\(cat)]' (\(path)) 레코드가 추가되었습니다."
    }
    // [SystemSettingsSheetView.swift - 블럭 6/8]
    /// 천문연구원 특일 API 및 정규장 마감 전 자동 일괄 청산 정책 섹션 뷰 (개장·마감 시각은 WebSocket 0s 실시간 동기화)
    private var scheduleAndHolidaySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("한국천문연구원(KASI) 특일 정보 OpenAPI 및 휴장일 관리")
                        .scaledFont(size: 14, weight: .bold, scale: fontScale)
                    Spacer()
                    Button {
                        settings = settings.normalizedRateLimitSettings()
                        SystemSettingsStore.save(settings)
                        Task {
                            await container.applyCurrentRateLimitSettings()
                            showHolidayManagerSheet = true
                        }
                    } label: {
                        Label("휴장일 달력 관리 (SwiftData)", systemImage: "calendar.badge.plus")
                            .scaledFont(size: 11.5, weight: .semibold, scale: fontScale)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .help("SwiftData 저장소에 KRX 공휴일·단축개장일을 달력에서 직접 등록·수정·삭제하고 천문연구원 API를 동기화합니다.")
                }
                
                VStack(alignment: .leading, spacing: 8) {
                    labeledTextField(title: "천문연구원 특일 Endpoint", text: $settings.kasiHolidayEndpointURL)
                    labeledTextField(title: "천문연구원 인증키 (Keychain)", text: $settings.kasiHolidayApiKey)
                        .onChange(of: settings.kasiHolidayApiKey) { _, newValue in
                            KeychainCredentialStore().saveKasiHolidayApiKey(newValue)
                        }
                    
                    HStack(spacing: 8) {
                        Text("조회 대상 연도 (solYear)")
                            .scaledFont(size: 12, scale: fontScale)
                            .frame(width: 185, alignment: .leading)
                        
                        TextField("2026", value: $settings.kasiHolidayTargetYear, format: .number.grouping(.never))
                            .scaledFont(size: 12, weight: .bold, design: .monospaced, scale: fontScale)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 90)
                            .multilineTextAlignment(.trailing)
                        
                        Stepper("", value: $settings.kasiHolidayTargetYear, in: 2000...2100)
                            .labelsHidden()
                        
                        Button("현재 연도") {
                            settings.kasiHolidayTargetYear = SystemRuntimeSettings.currentKSTYear()
                        }
                        .scaledFont(size: 10.5, weight: .semibold, scale: fontScale)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        
                        Spacer()
                    }
                    
                    Text("• 인증키는 macOS Keychain에 암호화 영구 보관되어 앱을 재빌드해도 초기화되지 않습니다.")
                        .scaledFont(size: 10.5, scale: fontScale)
                        .foregroundColor(.secondary)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            }
            
            Divider()
            
            VStack(alignment: .leading, spacing: 10) {
                Text("장 운영시간 동기화 방식 및 마감 전 자동 일괄 청산 정책")
                    .scaledFont(size: 14, weight: .bold, scale: fontScale)
                
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .foregroundColor(.green)
                        Text("개장·마감 시각은 키움 WebSocket 실시간 장시작시간(0s · 장운영구분 215) 패킷으로부터 자동 동기화되므로 별도의 개장·마감 시각 입력이 필요하지 않습니다. (수능일·연초 지연 개장 및 코스피·코스닥 사이드카 자동 반영)")
                            .scaledFont(size: 11, scale: fontScale)
                            .foregroundColor(.secondary)
                    }
                    
                    Divider()
                    
                    Toggle(isOn: $settings.enableAutoLiquidateBeforeClose) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("정규장 마감 전 보유 물량 자동 일괄 청산")
                                .scaledFont(size: 12.5, weight: .semibold, scale: fontScale)
                            Text("활성화 시 지정된 시각(또는 WebSocket 0s '2' 마감 10분 전 알림 수신 시)에 정규장 보유 포지션을 일괄 시장가 청산합니다.")
                                .scaledFont(size: 10.5, scale: fontScale)
                                .foregroundColor(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                    
                    if settings.enableAutoLiquidateBeforeClose {
                        timePickerRow(
                            title: "정규장 마감 전 일괄 청산 시각 (KST)",
                            hour: $settings.autoLiquidateHour,
                            minute: $settings.autoLiquidateMinute
                        )
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            }
        }
    }
    // [SystemSettingsSheetView.swift - 블럭 7/8]
    /// 거래소별 왕복 거래비용률(KRX 단일, NXT 메이커/테이커 차등) 및 안전 마진 설정 섹션 뷰
    private var tradingCostSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("거래소별 왕복 거래비용률 (수수료 + 증권거래세) 및 안전 마진 설정")
                .scaledFont(size: 14, weight: .bold, scale: fontScale)
            
            VStack(alignment: .leading, spacing: 12) {
                costRateInputRow(
                    title: "KRX (한국거래소) 왕복 거래비용률 (%)",
                    subtitle: "단일 요율 체계 (위탁수수료 + 유관기관 제비용 약 0.0023% + 매도 시 증권거래세 포함)",
                    value: $settings.roundTripCostPercent,
                    placeholder: "0.20"
                )
                
                Divider()
                
                costRateInputRow(
                    title: "NXT 메이커(Maker · 지정가) 왕복 거래비용률 (%)",
                    subtitle: "유동성 공급 지정가 체결 시 유관기관 제비용 약 0.0013% 적용 (KRX 대비 약 40% 절감)",
                    value: $settings.nxtMakerRoundTripCostPercent,
                    placeholder: "0.198"
                )
                
                Divider()
                
                costRateInputRow(
                    title: "NXT 테이커(Taker · 시장가) 왕복 거래비용률 (%)",
                    subtitle: "기존 호가 즉시 체결 시 유관기관 제비용 약 0.0018% 적용 (KRX 대비 약 20% 절감)",
                    value: $settings.nxtTakerRoundTripCostPercent,
                    placeholder: "0.199"
                )
                
                Divider()
                
                costRateInputRow(
                    title: "매수 주문가능금액 안전 마진 (%)",
                    subtitle: "미수 방지(현금 100%) 매수 수량 산출 시 수수료·호가 변동을 고려해 여유분으로 남겨두는 비율",
                    value: $settings.buySafetyMarginPercent,
                    placeholder: "0.05"
                )
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            
            Text("• 증권거래세는 KRX와 NXT 모두 동일하게 부과되며, 온라인 비대면 평생우대(위탁수수료 무료) 계좌에서는 NXT 유관기관 제비용 절감 효과가 그대로 반영됩니다.")
                .scaledFont(size: 10.5, scale: fontScale)
                .foregroundColor(.secondary)
        }
    }
    
    /// 개별 거래비용률 또는 안전 마진 숫자 입력 행 헬퍼 뷰
    private func costRateInputRow(
        title: String,
        subtitle: String,
        value: Binding<Double>,
        placeholder: String
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .scaledFont(size: 12.5, weight: .semibold, scale: fontScale)
                Text(subtitle)
                    .scaledFont(size: 10.5, scale: fontScale)
                    .foregroundColor(.secondary)
            }
            Spacer()
            TextField(placeholder, value: value, format: .number)
                .scaledFont(size: 12.5, weight: .bold, design: .monospaced, scale: fontScale)
                .textFieldStyle(.roundedBorder)
                .frame(width: 90)
                .multilineTextAlignment(.trailing)
            Text("%")
                .scaledFont(size: 12, scale: fontScale)
                .foregroundColor(.secondary)
        }
    }
    
    /// 전체 환경설정 JSON 백업 내보내기 및 불러오기 섹션 뷰
    private var backupAndRestoreSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("전체 환경설정 백업 내보내기 및 불러오기 (JSON)")
                .scaledFont(size: 14, weight: .bold, scale: fontScale)
            
            VStack(alignment: .leading, spacing: 10) {
                Text("백업 파일에 포함되는 항목:")
                    .scaledFont(size: 12.5, weight: .semibold, scale: fontScale)
                
                Text("• 키움증권 API 인증키(App Key · Secret Key · 계좌번호) 및 투자 모드\n• 현재 등록된 관심종목 바스켓 및 저장된 전략 프리셋 전체\n• 거래소(KRX/NXT/SOR), 서버 URL, 천문연구원 특일 API 인증키 및 청산 정책 설정")
                    .scaledFont(size: 11.5, scale: fontScale)
                    .foregroundColor(.secondary)
                    .lineSpacing(4)
                
                HStack(spacing: 12) {
                    Button {
                        handleExportJSON()
                    } label: {
                        Label("전체 백업 내보내기 (JSON 저장)", systemImage: "square.and.arrow.up")
                            .scaledFont(size: 12.5, weight: .semibold, scale: fontScale)
                    }
                    .buttonStyle(.borderedProminent)
                    
                    Button {
                        handleImportJSON()
                    } label: {
                        Label("백업 불러오기 (JSON 복원)", systemImage: "square.and.arrow.down")
                            .scaledFont(size: 12.5, weight: .semibold, scale: fontScale)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.top, 4)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }
    // [SystemSettingsSheetView.swift - 블럭 8/8]
    /// 전체 환경설정(API키·관심종목·전략프리셋·시스템설정)을 JSON 파일로 저장하는 핸들러 메서드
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
        
        var exportSettings = settings
        exportSettings.kasiHolidayApiKey = KeychainCredentialStore().loadKasiHolidayApiKey()
        
        let result = AppConfigurationBackupService.exportBackupToFile(
            credentialsDTO: dto,
            watchlist: viewModel.watchlist,
            currentSettings: exportSettings,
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
    
    /// JSON 백업 파일에서 환경설정을 불러와 복원하는 핸들러 메서드
    private func handleImportJSON() {
        let result = AppConfigurationBackupService.importBackupFromFile()
        switch result {
        case .success(let snapshot):
            self.settings = snapshot.systemSettings.normalizedRateLimitSettings()
            SystemSettingsStore.save(self.settings)
            Task {
                await container.applyCurrentRateLimitSettings()
            }
            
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
    
    /// 좌측 라벨과 우측 텍스트 필드로 구성된 행 헬퍼 뷰
    private func labeledTextField(title: String, text: Binding<String>) -> some View {
        HStack {
            Text(title)
                .scaledFont(size: 12, scale: fontScale)
                .frame(width: 185, alignment: .leading)
            TextField("", text: text)
                .scaledFont(size: 12, design: .monospaced, scale: fontScale)
                .textFieldStyle(.roundedBorder)
        }
    }
    
    /// 시·분 스테퍼 선택 행 헬퍼 뷰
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
