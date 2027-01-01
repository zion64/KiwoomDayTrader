// [블럭 1/6]
// ============================================================================
// 파일명: KRXHolidayManagerSheetView.swift
// 설명: 월간 달력 뷰(휴장일·단축개장일 시각화)와 solYear API 동기화, 수능일·연초 개장일 시각 등록·수정·삭제 시트 모듈
// 변경이력:
// 1. 2026-12-27 12:05, SwiftData 기반 KRX 휴장일 등록·수정·삭제 관리 모달 시트 초기 구현
// 2. 2026-12-27 12:07, PersistentIdentifier 타입 인식을 위해 import SwiftData 추가
// 3. 2026-12-27 12:25, 데이터 출처 배지(사용자 등록 vs 천문연구원 API) 및 [지금 API 동기화] 버튼·상태 표시 추가
// 4. 2026-12-27 13:02, 좌측 월간 달력 그리드 뷰(날짜 클릭 선택 및 휴장일 사유 뱃지) + 우측 등록·수정·삭제 관리 패널 2단 레이아웃 구현
// 5. 2026-12-27 13:10, 상단 툴바에 조회 연도(solYear) 직접 입력 및 스테퍼 컨트롤 추가(디폴트 현재 연도 자동 세팅)
// 6. 2026-12-27 13:30, 수능일(10:00~16:30)·연초 개장일(10:00~15:30) 등 단축·지연 개장 시각 설정 및 달력 주황색 뱃지 시각화 추가
// 7. 2026-12-27 13:58, macOS .sheet NSWindow에 .resizable 스타일 마스크를 부여하는 ResizableSheetWindowAccessor 적용
// 8. 2026-12-27 16:45, 날짜 표기 yyyy-MM-dd 통일 및 목록 날짜·오늘 뱃지·매년 반복·키 라벨 줄바꿈 방지 레이아웃 정비
// ============================================================================

import SwiftUI
import SwiftData
import AppKit

/// 달력 그리드 개별 날짜 셀 모델
private struct HolidayCalendarCell: Identifiable {
    let id: String
    let date: Date?
    let dayNumber: Int
    let weekday: Int
    let isToday: Bool
    let holidayReason: String?
    let holidaySource: String?
    let isSpecialTradingDay: Bool
    let customTimeRangeText: String?
}

/// KRX 휴장일·단축개장일 달력 시각화 및 등록·수정·삭제·API 동기화 관리 모달 시트 뷰 구조체
struct KRXHolidayManagerSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject private var store = KRXHolidayStore.shared
    
    @State private var targetSyncYear: Int = SystemSettingsStore.current.kasiHolidayTargetYear
    @State private var displayedMonth: Date = Date()
    @State private var selectedDate: Date = Date()
    @State private var showDatePickerPopover: Bool = false
    @State private var reasonText: String = ""
    @State private var isAnnualRecurring: Bool = false
    
    @State private var isSpecialTradingDay: Bool = false
    @State private var customOpenHour: Int = 10
    @State private var customOpenMinute: Int = 0
    @State private var customLiquidateHour: Int = 16
    @State private var customLiquidateMinute: Int = 15
    @State private var customCloseHour: Int = 16
    @State private var customCloseMinute: Int = 30
    
    @State private var editingRecordID: PersistentIdentifier?
    @State private var editReasonText: String = ""
    @State private var editIsAnnual: Bool = false
    
    private let seoulTimeZone = TimeZone(identifier: "Asia/Seoul")!
    private let weekdayHeaders = ["일", "월", "화", "수", "목", "금", "토"]
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerToolbarView
            
            if let syncMsg = store.lastApiSyncStatus {
                Text(syncMsg)
                    .scaledFont(size: 11, weight: .medium, scale: fontScale)
                    .foregroundColor(syncMsg.contains("오류") || syncMsg.contains("먼저") ? .red : .green)
            }
            
            Divider()
            
            HStack(alignment: .top, spacing: 16) {
                leftCalendarPane
                    .frame(width: 460)
                
                Divider()
                
                rightManagementPane
                    .frame(maxWidth: .infinity)
            }
            .frame(maxHeight: .infinity)
            
            Divider()
            
            HStack {
                legendRowView
                Spacer()
                Button("닫기") {
                    dismiss()
                }
                .scaledFont(size: 12, weight: .semibold, scale: fontScale)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(
            minWidth: 1020,
            idealWidth: 1080,
            maxWidth: .infinity,
            minHeight: 630,
            idealHeight: 680,
            maxHeight: .infinity
        )
        .background(ResizableSheetWindowAccessor(minSize: NSSize(width: 1020, height: 630)))
        .onAppear {
            self.targetSyncYear = SystemSettingsStore.current.kasiHolidayTargetYear
            store.reloadAll()
            prefillSelectedDateForm(for: selectedDate)
        }
    }
    // [블럭 2/6]
        /// 상단 타이틀 및 사용자 지정 solYear 천문연구원 API 동기화 버튼 바
        private var headerToolbarView: some View {
            HStack(spacing: 10) {
                Image(systemName: "calendar.badge.checkmark")
                    .scaledFont(size: 17, weight: .bold, scale: fontScale)
                    .foregroundColor(.accentColor)
                
                VStack(alignment: .leading, spacing: 2) {
                    Text("한국거래소(KRX) 휴장일 및 단축·지연 개장일 관리 (SwiftData)")
                        .scaledFont(size: 15, weight: .bold, scale: fontScale)
                    Text("종일 휴장일뿐만 아니라 수능일·연초 개장일 등 개장·마감 시각이 달라지는 단축·지연 개장일도 달력에서 직접 관리합니다.")
                        .scaledFont(size: 10.5, scale: fontScale)
                        .foregroundColor(.secondary)
                }
                
                Spacer()
                
                HStack(spacing: 4) {
                    Text("동기화할 연도")
                        .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: true, vertical: false)
                    
                    TextField("2026", value: $targetSyncYear, format: .number.grouping(.never))
                        .scaledFont(size: 11.5, weight: .bold, design: .monospaced, scale: fontScale)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 64)
                        .multilineTextAlignment(.trailing)
                        .onChange(of: targetSyncYear) { _, newYear in
                            if (2000...2100).contains(newYear) {
                                var updated = SystemSettingsStore.current
                                updated.kasiHolidayTargetYear = newYear
                                SystemSettingsStore.save(updated)
                            }
                        }
                    
                    Stepper("", value: $targetSyncYear, in: 2000...2100)
                        .labelsHidden()
                }
                
                Button {
                    Task {
                        var updated = SystemSettingsStore.current
                        updated.kasiHolidayTargetYear = targetSyncYear
                        SystemSettingsStore.save(updated)
                        await store.syncFromKasiOpenApiIfNeeded(force: true, overrideTargetYear: targetSyncYear)
                        prefillSelectedDateForm(for: selectedDate)
                    }
                } label: {
                    Label(
                        store.isSyncingApi ? "동기화 중..." : "지금 API 동기화",
                        systemImage: "arrow.triangle.2.circlepath"
                    )
                    .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.isSyncingApi)
                
                Text("총 \(store.records.count)건")
                    .scaledFont(size: 11, weight: .bold, design: .monospaced, scale: fontScale)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.secondary.opacity(0.14)))
                    .fixedSize()
            }
        }
        
        /// 좌측 월간 달력 그리드 패널
        private var leftCalendarPane: some View {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Button {
                        shiftMonth(by: -12)
                    } label: {
                        Image(systemName: "chevron.left.2")
                            .scaledFont(size: 11, weight: .bold, scale: fontScale)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("이전 연도")
                    
                    Button {
                        shiftMonth(by: -1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .scaledFont(size: 11, weight: .bold, scale: fontScale)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("이전 달")
                    
                    Spacer()
                    
                    Text(formattedYearMonth(displayedMonth))
                        .scaledFont(size: 15, weight: .bold, design: .monospaced, scale: fontScale)
                        .lineLimit(1)
                        .fixedSize()
                    
                    Spacer()
                    
                    Button("오늘") {
                        let now = Date()
                        displayedMonth = now
                        selectedDate = now
                        prefillSelectedDateForm(for: now)
                    }
                    .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    
                    Button {
                        shiftMonth(by: 1)
                    } label: {
                        Image(systemName: "chevron.right")
                            .scaledFont(size: 11, weight: .bold, scale: fontScale)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("다음 달")
                    
                    Button {
                        shiftMonth(by: 12)
                    } label: {
                        Image(systemName: "chevron.right.2")
                            .scaledFont(size: 11, weight: .bold, scale: fontScale)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("다음 연도")
                }
                
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                    ForEach(0..<7, id: \.self) { idx in
                        Text(weekdayHeaders[idx])
                            .scaledFont(size: 11, weight: .bold, scale: fontScale)
                            .foregroundColor(idx == 0 ? .red : (idx == 6 ? .blue : .secondary))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    
                    ForEach(buildMonthCells()) { cell in
                        calendarCellView(cell)
                    }
                }
                
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        }
    // [블럭 3/6]
        /// 개별 날짜 셀 뷰
        @ViewBuilder
        private func calendarCellView(_ cell: HolidayCalendarCell) -> some View {
            if let date = cell.date {
                let isSelected = isSameKSTDay(date, selectedDate)
                let isWeekend = (cell.weekday == 1 || cell.weekday == 7)
                let hasCustomEntry = (cell.holidayReason != nil)
                let isUserSource = (cell.holidaySource == KRXHolidaySourceType.user)
                
                let dayTextColor: Color = {
                    if cell.isSpecialTradingDay { return .orange }
                    if cell.weekday == 1 || hasCustomEntry { return .red }
                    if cell.weekday == 7 { return .blue }
                    return .primary
                }()
                
                let cellBackground: Color = {
                    if cell.isSpecialTradingDay {
                        return Color.orange.opacity(0.16)
                    }
                    if hasCustomEntry {
                        return isUserSource ? Color.purple.opacity(0.16) : Color.red.opacity(0.13)
                    }
                    if isWeekend {
                        return Color.secondary.opacity(0.07)
                    }
                    return Color(nsColor: .windowBackgroundColor).opacity(0.65)
                }()
                
                Button {
                    selectedDate = date
                    prefillSelectedDateForm(for: date)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 3) {
                            Text("\(cell.dayNumber)")
                                .scaledFont(size: 12, weight: .bold, design: .monospaced, scale: fontScale)
                                .foregroundColor(dayTextColor)
                                .lineLimit(1)
                                .fixedSize()
                            
                            if cell.isToday {
                                Text("오늘")
                                    .scaledFont(size: 7.5, weight: .bold, scale: fontScale)
                                    .lineLimit(1)
                                    .fixedSize()
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.accentColor))
                                    .foregroundColor(.white)
                            }
                            Spacer(minLength: 0)
                        }
                        
                        if let reason = cell.holidayReason {
                            Text(reason)
                                .scaledFont(size: 8.8, weight: .semibold, scale: fontScale)
                                .foregroundColor(cell.isSpecialTradingDay ? .orange : (isUserSource ? .purple : .red))
                                .lineLimit(1)
                            
                            if let timeRange = cell.customTimeRangeText {
                                Text(timeRange)
                                    .scaledFont(size: 8, weight: .bold, design: .monospaced, scale: fontScale)
                                    .foregroundColor(.orange)
                                    .lineLimit(1)
                            }
                        } else if isWeekend {
                            Text("주말 휴장")
                                .scaledFont(size: 8.5, scale: fontScale)
                                .foregroundColor(.secondary.opacity(0.75))
                                .lineLimit(1)
                        }
                        
                        Spacer(minLength: 0)
                    }
                    .padding(5)
                    .frame(maxWidth: .infinity, minHeight: 62, maxHeight: 62, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(cellBackground))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                isSelected ? Color.accentColor : (cell.isToday ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.18)),
                                lineWidth: isSelected ? 2.2 : 1.0
                            )
                    )
                }
                .buttonStyle(.plain)
            } else {
                Color.clear
                    .frame(maxWidth: .infinity, minHeight: 62, maxHeight: 62)
            }
        }
    // [블럭 4/6]
        /// 우측 선택 날짜 등록·수정 카드 및 전체 일정 목록 패널
        private var rightManagementPane: some View {
            VStack(alignment: .leading, spacing: 10) {
                addHolidayInputCard
                
                HStack {
                    Text("등록된 전체 휴장일 · 단축개장일 목록")
                        .scaledFont(size: 12.5, weight: .bold, scale: fontScale)
                    Spacer()
                    Text("목록 항목 클릭 시 해당 월로 이동")
                        .scaledFont(size: 10, scale: fontScale)
                        .foregroundColor(.secondary)
                }
                
                if store.records.isEmpty {
                    VStack(spacing: 8) {
                        Spacer()
                        Image(systemName: "calendar")
                            .scaledFont(size: 26, scale: fontScale)
                            .foregroundColor(.secondary)
                        Text("등록된 일정이 없습니다.")
                            .scaledFont(size: 12, scale: fontScale)
                            .foregroundColor(.secondary)
                        Text("좌측 달력에서 날짜를 클릭해 등록하거나 [지금 API 동기화] 버튼을 눌러주세요.")
                            .scaledFont(size: 10.5, scale: fontScale)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    List {
                        ForEach(store.records) { record in
                            holidayRowView(record)
                        }
                    }
                    .listStyle(.inset)
                }
            }
        }
        
        /// 선택된 날짜의 종일 휴장 / 단축·지연 개장 등록·수정 입력 카드
        private var addHolidayInputCard: some View {
            let matched = findHolidayRecord(for: selectedDate)
            let formattedSelectedDate = store.formatDateKey(for: selectedDate, isAnnualRecurring: false)
            
            return VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Button {
                        showDatePickerPopover.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "calendar")
                                .scaledFont(size: 11, scale: fontScale)
                                .foregroundColor(.accentColor)
                            Text(formattedSelectedDate)
                                .scaledFont(size: 12, weight: .bold, design: .monospaced, scale: fontScale)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .windowBackgroundColor)))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showDatePickerPopover) {
                        DatePicker(
                            "선택 날짜",
                            selection: $selectedDate,
                            displayedComponents: .date
                        )
                        .datePickerStyle(.graphical)
                        .environment(\.locale, Locale(identifier: "ko_KR"))
                        .labelsHidden()
                        .padding(12)
                        .onChange(of: selectedDate) { _, newDate in
                            displayedMonth = newDate
                            prefillSelectedDateForm(for: newDate)
                            showDatePickerPopover = false
                        }
                    }
                    
                    Picker("일정 유형", selection: $isSpecialTradingDay) {
                        Text("종일 휴장").tag(false)
                        Text("단축·지연 개장").tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 175)
                    
                    Toggle(isOn: $isAnnualRecurring) {
                        Text("매년 반복")
                            .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .toggleStyle(.checkbox)
                    .fixedSize()
                    
                    Spacer(minLength: 4)
                    
                    Text("키: \(store.formatDateKey(for: selectedDate, isAnnualRecurring: isAnnualRecurring))")
                        .scaledFont(size: 10.5, weight: .semibold, design: .monospaced, scale: fontScale)
                        .foregroundColor(.accentColor)
                        .lineLimit(1)
                        .fixedSize()
                }
                
                if isSpecialTradingDay {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text("프리셋:")
                                .scaledFont(size: 10.5, weight: .semibold, scale: fontScale)
                                .foregroundColor(.secondary)
                            
                            Button("수능일 (10:00~16:30)") {
                                if reasonText.isEmpty { reasonText = "대학수학능력시험일" }
                                customOpenHour = 10; customOpenMinute = 0
                                customLiquidateHour = 16; customLiquidateMinute = 15
                                customCloseHour = 16; customCloseMinute = 30
                            }
                            .scaledFont(size: 10, weight: .semibold, scale: fontScale)
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            
                            Button("연초 개장일 (10:00~15:30)") {
                                if reasonText.isEmpty { reasonText = "연초 개장일" }
                                customOpenHour = 10; customOpenMinute = 0
                                customLiquidateHour = 15; customLiquidateMinute = 15
                                customCloseHour = 15; customCloseMinute = 30
                            }
                            .scaledFont(size: 10, weight: .semibold, scale: fontScale)
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        
                        HStack(spacing: 10) {
                            compactTimeEditor(title: "개장", hour: $customOpenHour, minute: $customOpenMinute)
                            compactTimeEditor(title: "청산", hour: $customLiquidateHour, minute: $customLiquidateMinute)
                            compactTimeEditor(title: "종료", hour: $customCloseHour, minute: $customCloseMinute)
                        }
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.10)))
                }
                
                HStack(spacing: 8) {
                    TextField(
                        isSpecialTradingDay ? "사유 입력 (예: 대학수학능력시험일, 연초 개장일)" : "휴장 사유 입력 (예: 근로자의 날, 연말 휴장일)",
                        text: $reasonText
                    )
                    .scaledFont(size: 12, scale: fontScale)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        addHoliday()
                    }
                    
                    Button {
                        addHoliday()
                    } label: {
                        Label(matched != nil ? "수정 저장" : "사용자 등록", systemImage: matched != nil ? "checkmark.circle.fill" : "plus.circle.fill")
                            .scaledFont(size: 11.5, weight: .bold, scale: fontScale)
                            .lineLimit(1)
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize()
                    .disabled(reasonText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    
                    if let existing = matched {
                        Button(role: .destructive) {
                            store.deleteRecord(existing)
                            reasonText = ""
                            isSpecialTradingDay = false
                        } label: {
                            Image(systemName: "trash")
                                .scaledFont(size: 11, scale: fontScale)
                        }
                        .buttonStyle(.bordered)
                        .help("선택한 날짜의 일정 삭제")
                    }
                }
            }
            .padding(11)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        }
    // [블럭 5/6]
        private func compactTimeEditor(title: String, hour: Binding<Int>, minute: Binding<Int>) -> some View {
            HStack(spacing: 3) {
                Text(title)
                    .scaledFont(size: 10.5, weight: .bold, scale: fontScale)
                    .foregroundColor(.orange)
                TextField("10", value: hour, format: .number)
                    .scaledFont(size: 11, weight: .bold, design: .monospaced, scale: fontScale)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 34)
                    .multilineTextAlignment(.center)
                Text(":")
                    .scaledFont(size: 11, weight: .bold, scale: fontScale)
                TextField("00", value: minute, format: .number)
                    .scaledFont(size: 11, weight: .bold, design: .monospaced, scale: fontScale)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 34)
                    .multilineTextAlignment(.center)
            }
        }
        
        /// 개별 일정 목록 행
        @ViewBuilder
        private func holidayRowView(_ record: KRXHolidayRecord) -> some View {
            let isEditing = (editingRecordID == record.persistentModelID)
            let isUserSource = (record.source == KRXHolidaySourceType.user)
            
            if isEditing {
                HStack(spacing: 8) {
                    Text(record.dateKey)
                        .scaledFont(size: 11.5, weight: .bold, design: .monospaced, scale: fontScale)
                        .lineLimit(1)
                        .frame(width: 96 * fontScale, alignment: .leading)
                    
                    TextField("사유", text: $editReasonText)
                        .scaledFont(size: 11.5, scale: fontScale)
                        .textFieldStyle(.roundedBorder)
                    
                    Toggle("반복", isOn: $editIsAnnual)
                        .scaledFont(size: 10.5, scale: fontScale)
                        .toggleStyle(.checkbox)
                        .fixedSize()
                    
                    Button("저장") {
                        store.updateRecord(record, newReason: editReasonText, newIsAnnual: editIsAnnual)
                        editingRecordID = nil
                    }
                    .scaledFont(size: 10.5, weight: .semibold, scale: fontScale)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    
                    Button("취소") {
                        editingRecordID = nil
                    }
                    .scaledFont(size: 10.5, scale: fontScale)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.vertical, 2)
            } else {
                HStack(spacing: 8) {
                    Text(record.dateKey)
                        .scaledFont(size: 11.5, weight: .bold, design: .monospaced, scale: fontScale)
                        .lineLimit(1)
                        .frame(width: 96 * fontScale, alignment: .leading)
                    
                    if record.isSpecialTradingDay {
                        Text(String(format: "%02d:%02d~%02d:%02d", record.customOpenHour, record.customOpenMinute, record.customCloseHour, record.customCloseMinute))
                            .scaledFont(size: 9, weight: .bold, design: .monospaced, scale: fontScale)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.orange.opacity(0.18)))
                            .foregroundColor(.orange)
                    } else {
                        Text(isUserSource ? "사용자" : "API")
                            .scaledFont(size: 9, weight: .bold, scale: fontScale)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(isUserSource ? Color.purple.opacity(0.16) : Color.green.opacity(0.16)))
                            .foregroundColor(isUserSource ? .purple : .green)
                    }
                    
                    Text(record.reason)
                        .scaledFont(size: 12, weight: .medium, scale: fontScale)
                        .lineLimit(1)
                    
                    Spacer(minLength: 4)
                    
                    Button {
                        jumpCalendarToRecord(record)
                        editingRecordID = record.persistentModelID
                        editReasonText = record.reason
                        editIsAnnual = record.isAnnualRecurring
                    } label: {
                        Image(systemName: "pencil")
                            .scaledFont(size: 10.5, scale: fontScale)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    
                    Button(role: .destructive) {
                        store.deleteRecord(record)
                    } label: {
                        Image(systemName: "trash")
                            .scaledFont(size: 10.5, scale: fontScale)
                            .foregroundColor(.red)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
                .onTapGesture {
                    jumpCalendarToRecord(record)
                }
            }
        }
        
        /// 하단 색상 범례 바
        private var legendRowView: some View {
            HStack(spacing: 14) {
                legendBadge(color: .red, title: "천문연구원 API 공휴일")
                legendBadge(color: .purple, title: "사용자 등록·보호 휴장일")
                legendBadge(color: .orange, title: "단축·지연 개장일 (수능일·연초 개장 등)")
                legendBadge(color: .secondary, title: "토·일요일 주말 휴장")
            }
        }
        
        private func legendBadge(color: Color, title: String) -> some View {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(color.opacity(0.25))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(color, lineWidth: 1))
                    .frame(width: 12, height: 12)
                Text(title)
                    .scaledFont(size: 10.5, scale: fontScale)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
    // [블럭 6/6]
        // MARK: - 달력 계산 및 날짜 매칭 헬퍼 메서드
        
        private var kstCalendar: Calendar {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = seoulTimeZone
            return cal
        }
        
        private func formattedYearMonth(_ date: Date) -> String {
            let formatter = DateFormatter()
            formatter.timeZone = seoulTimeZone
            formatter.dateFormat = "yyyy년 MM월"
            return formatter.string(from: date)
        }
        
        private func shiftMonth(by months: Int) {
            if let shifted = kstCalendar.date(byAdding: .month, value: months, to: displayedMonth) {
                displayedMonth = shifted
            }
        }
        
        private func isSameKSTDay(_ lhs: Date, _ rhs: Date) -> Bool {
            let c1 = kstCalendar.dateComponents([.year, .month, .day], from: lhs)
            let c2 = kstCalendar.dateComponents([.year, .month, .day], from: rhs)
            return c1.year == c2.year && c1.month == c2.month && c1.day == c2.day
        }
        
        private func findHolidayRecord(for date: Date) -> KRXHolidayRecord? {
            let fullKey = store.formatDateKey(for: date, isAnnualRecurring: false)
            if let exact = store.records.first(where: { !$0.isAnnualRecurring && $0.dateKey == fullKey }) {
                return exact
            }
            let mmddKey = store.formatDateKey(for: date, isAnnualRecurring: true)
            return store.records.first(where: { $0.isAnnualRecurring && $0.dateKey == mmddKey })
        }
        
        private func prefillSelectedDateForm(for date: Date) {
            if let existing = findHolidayRecord(for: date) {
                reasonText = existing.reason
                isAnnualRecurring = existing.isAnnualRecurring
                isSpecialTradingDay = existing.isSpecialTradingDay
                customOpenHour = existing.customOpenHour
                customOpenMinute = existing.customOpenMinute
                customLiquidateHour = existing.customLiquidateHour
                customLiquidateMinute = existing.customLiquidateMinute
                customCloseHour = existing.customCloseHour
                customCloseMinute = existing.customCloseMinute
            } else {
                reasonText = ""
                isAnnualRecurring = false
                isSpecialTradingDay = false
                customOpenHour = 10
                customOpenMinute = 0
                customLiquidateHour = 16
                customLiquidateMinute = 15
                customCloseHour = 16
                customCloseMinute = 30
            }
        }
        
        private func jumpCalendarToRecord(_ record: KRXHolidayRecord) {
            var targetYear = kstCalendar.component(.year, from: displayedMonth)
            let parts = record.dateKey.split(separator: "-").compactMap { Int($0) }
            var month = 1
            var day = 1
            if parts.count == 3 {
                targetYear = parts[0]
                month = parts[1]
                day = parts[2]
            } else if parts.count == 2 {
                month = parts[0]
                day = parts[1]
            }
            var comps = DateComponents()
            comps.timeZone = seoulTimeZone
            comps.year = targetYear
            comps.month = month
            comps.day = day
            comps.hour = 12
            if let targetDate = kstCalendar.date(from: comps) {
                displayedMonth = targetDate
                selectedDate = targetDate
                prefillSelectedDateForm(for: targetDate)
            }
        }
        
        private func buildMonthCells() -> [HolidayCalendarCell] {
            let cal = kstCalendar
            let comps = cal.dateComponents([.year, .month], from: displayedMonth)
            guard let year = comps.year, let month = comps.month else { return [] }
            
            var firstDayComps = DateComponents()
            firstDayComps.timeZone = seoulTimeZone
            firstDayComps.year = year
            firstDayComps.month = month
            firstDayComps.day = 1
            firstDayComps.hour = 12
            
            guard let firstDate = cal.date(from: firstDayComps),
                  let dayRange = cal.range(of: .day, in: .month, for: firstDate) else {
                return []
            }
            
            let firstWeekday = cal.component(.weekday, from: firstDate)
            let leadingEmptyCount = firstWeekday - 1
            let today = Date()
            
            var cells: [HolidayCalendarCell] = []
            for idx in 0..<leadingEmptyCount {
                cells.append(
                    HolidayCalendarCell(
                        id: "empty-lead-\(idx)",
                        date: nil,
                        dayNumber: 0,
                        weekday: idx + 1,
                        isToday: false,
                        holidayReason: nil,
                        holidaySource: nil,
                        isSpecialTradingDay: false,
                        customTimeRangeText: nil
                    )
                )
            }
            
            for day in dayRange {
                var dayComps = firstDayComps
                dayComps.day = day
                guard let date = cal.date(from: dayComps) else { continue }
                let weekday = cal.component(.weekday, from: date)
                let matched = findHolidayRecord(for: date)
                let rangeText = matched.flatMap { rec -> String? in
                    guard rec.isSpecialTradingDay else { return nil }
                    return String(format: "%02d:%02d~%02d:%02d", rec.customOpenHour, rec.customOpenMinute, rec.customCloseHour, rec.customCloseMinute)
                }
                cells.append(
                    HolidayCalendarCell(
                        id: "\(year)-\(month)-\(day)",
                        date: date,
                        dayNumber: day,
                        weekday: weekday,
                        isToday: isSameKSTDay(date, today),
                        holidayReason: matched?.reason,
                        holidaySource: matched?.source,
                        isSpecialTradingDay: matched?.isSpecialTradingDay ?? false,
                        customTimeRangeText: rangeText
                    )
                )
            }
            
            let remainder = cells.count % 7
            if remainder > 0 {
                for idx in 0..<(7 - remainder) {
                    cells.append(
                        HolidayCalendarCell(
                            id: "empty-trail-\(idx)",
                            date: nil,
                            dayNumber: 0,
                            weekday: 1,
                            isToday: false,
                            holidayReason: nil,
                            holidaySource: nil,
                            isSpecialTradingDay: false,
                            customTimeRangeText: nil
                        )
                    )
                }
            }
            
            return cells
        }
        
        private func addHoliday() {
            let trimmed = reasonText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            store.upsertHoliday(
                date: selectedDate,
                reason: trimmed,
                isAnnualRecurring: isAnnualRecurring,
                isSpecialTradingDay: isSpecialTradingDay,
                openHour: min(23, max(0, customOpenHour)),
                openMinute: min(59, max(0, customOpenMinute)),
                liquidateHour: min(23, max(0, customLiquidateHour)),
                liquidateMinute: min(59, max(0, customLiquidateMinute)),
                closeHour: min(23, max(0, customCloseHour)),
                closeMinute: min(59, max(0, customCloseMinute))
            )
            prefillSelectedDateForm(for: selectedDate)
        }
    }
