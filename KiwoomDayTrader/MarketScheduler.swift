// [MarketScheduler.swift - 블럭 1/2]
// ============================================================================
// 파일명: MarketScheduler.swift
// 설명: 키움 WebSocket 0s(장시작시간 · 장운영구분 215 · 사이드카) 실시간 1순위 상태 전환 및 앱 전역 단일 장운영 상태 제공 모듈
// 변경이력:
// 1. 2026-12-26 00:50, KRX 휴장일 판별, 08:00~08:50 NXT 프리마켓 가동·청산 스케줄 및 09:00~15:30 정규장 상태 관리 구현
// 2. 2026-12-27 13:30, 당일 단축·지연 개장 시각(customTradingSchedule)이 등록되어 있으면 개장·일괄청산·마감 시각을 자동 적용
// 3. 2026-12-27 15:30, NXT 애프터마켓(15:40~20:00) 자동매매 및 19:58 종료 전 자동 일괄 청산 세션 판별 추가
// 4. 2026-12-28 08:13, NXT뿐만 아니라 SOR(최선집행) 거래소 선택 시에도 프리마켓·애프터마켓 세션이 정상 가동되도록 판별 조건 확장
// 5. 2026-12-29 18:57, WebSocket 0s(장운영구분 215 · 사이드카 G/H/I/J/X/Y) 1순위 실시간 상태 전환 및 전역 단일 세션 프로퍼티 통합
// ============================================================================

import Foundation
import Combine

/// 시장 운영 상태 열거형
enum MarketSessionStatus: String, Sendable {
    case preMarketWait = "장 시작 전 대기"
    case nxtPreMarketTrading = "NXT 프리마켓 가동중"
    case nxtPreMarketLiquidate = "NXT 프리마켓 일괄 청산"
    case activeTrading = "정규장 자동매매 중"
    case closingLiquidate = "장 마감 전 일괄 청산"
    case nxtAfterMarketTrading = "NXT 애프터마켓 가동중"
    case nxtAfterMarketLiquidate = "NXT 애프터마켓 일괄 청산"
    case marketClosed = "장 종료 (대기)"
    case holidayClosed = "휴장일 (주말·공휴일)"
}

/// 키움 실시간 0s(장시작시간) 스트림과 KRX 휴장일·청산 정책을 통합 관리하는 단일 시장 상태 스케줄러 클래스
@MainActor
final class MarketScheduler: ObservableObject {
    @Published private(set) var currentStatus: MarketSessionStatus = .preMarketWait
    @Published private(set) var holidayReason: String?
    @Published private(set) var specialScheduleNotice: String?
    @Published private(set) var isKospiSellSidecarActive: Bool = false
    @Published private(set) var isKosdaqSellSidecarActive: Bool = false
    @Published private(set) var lastRealtimeOperationCode: String?
    
    /// 현재 자동매매 진입이 허용되는 거래 시간대(NXT 프리마켓, 정규장, NXT 애프터마켓)인지 반환하는 계산 프로퍼티
    var isMarketOpen: Bool {
        if isSimulationOverride { return true }
        return currentStatus == .nxtPreMarketTrading
        || currentStatus == .activeTrading
        || currentStatus == .nxtAfterMarketTrading
    }
    
    /// 현재 NXT 프리마켓 또는 NXT·KRX 애프터마켓 연장 세션 구간인지 반환하는 단일 기준 프로퍼티
    var isNXTExtendedSessionActive: Bool {
        if isSimulationOverride { return false }
        return currentStatus == .nxtPreMarketTrading
        || currentStatus == .nxtPreMarketLiquidate
        || currentStatus == .nxtAfterMarketTrading
        || currentStatus == .nxtAfterMarketLiquidate
    }
    
    /// 현재 정규장(15:30) 마감 이후 애프터마켓 또는 장 종료 상태인지 반환하는 단일 기준 프로퍼티
    var isAfterRegularCloseOrClosed: Bool {
        if isSimulationOverride { return false }
        return currentStatus == .nxtAfterMarketTrading
        || currentStatus == .nxtAfterMarketLiquidate
        || currentStatus == .marketClosed
    }
    
    /// 지정된 시장(코스닥 여부)에 매도 사이드카(G 또는 I)가 발동 중인지 반환하는 헬퍼 메서드
    func isSidecarBlocked(isKosdaq: Bool) -> Bool {
        return isKosdaq ? isKosdaqSellSidecarActive : isKospiSellSidecarActive
    }
    
    private let stateActor: TradingStateActor
    private let isSimulationOverride: Bool
    private var timerTask: Task<Void, Never>?
    private var onLiquidationTriggered: (@Sendable () async -> Void)?
    
    private var realtimeOverriddenStatus: MarketSessionStatus?
    private var lastRealtimeDateKey: String?
    private var hasTriggeredNXTPreLiquidationToday: Bool = false
    private var hasTriggeredClosingLiquidationToday: Bool = false
    private var hasTriggeredNXTAfterLiquidationToday: Bool = false
    private let seoulTimeZone = TimeZone(identifier: "Asia/Seoul")!
    
    /// 상태 액터와 시뮬레이션 오버라이드 여부를 주입받아 스케줄러를 초기화하는 생성자
    init(stateActor: TradingStateActor, isSimulationOverride: Bool = false) {
        self.stateActor = stateActor
        self.isSimulationOverride = isSimulationOverride
        evaluateImmediateStatus()
    }
    
    /// 1초 주기 감시 루프를 시작하고 청산 시점 도달 시 콜백을 실행하도록 등록하는 메서드
    func startMonitoring(onLiquidate: @escaping @Sendable () async -> Void) {
        self.onLiquidationTriggered = onLiquidate
        timerTask?.cancel()
        evaluateImmediateStatus()
        
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                await self?.evaluateScheduleTick()
            }
        }
    }
    
    /// 감시 루프를 중단하는 메서드
    func stopMonitoring() {
        timerTask?.cancel()
        timerTask = nil
    }
    // [MarketScheduler.swift - 블럭 2/2]
    /// 키움 WebSocket 0s(장시작시간 · 장운영구분 215) 실시간 이벤트 수신 시 1순위로 장 상태와 사이드카를 갱신하는 메서드
    func applyRealtimeSessionNotice(_ notice: MarketSessionNotice) async {
        guard !isSimulationOverride else { return }
        
        let todayKey = currentSeoulDateKey(for: notice.timestamp)
        if lastRealtimeDateKey != todayKey {
            lastRealtimeDateKey = todayKey
            isKospiSellSidecarActive = false
            isKosdaqSellSidecarActive = false
            hasTriggeredNXTPreLiquidationToday = false
            hasTriggeredClosingLiquidationToday = false
            hasTriggeredNXTAfterLiquidationToday = false
        }
        
        let code = notice.operationCode
        self.lastRealtimeOperationCode = code
        let sys = SystemSettingsStore.current
        let supportsExtended = (sys.exchangeOption == .nxt || sys.exchangeOption == .sor)
        
        switch code {
        case "G":
            isKospiSellSidecarActive = true
        case "X":
            isKospiSellSidecarActive = false
        case "I":
            isKosdaqSellSidecarActive = true
        case "Y":
            isKosdaqSellSidecarActive = false
            
        case "P":
            if supportsExtended && sys.enableNXTPreMarket {
                realtimeOverriddenStatus = .nxtPreMarketTrading
                currentStatus = .nxtPreMarketTrading
            }
            
        case "Q":
            if supportsExtended && sys.enableNXTPreMarket && sys.autoLiquidateNXTPreMarket && !hasTriggeredNXTPreLiquidationToday {
                hasTriggeredNXTPreLiquidationToday = true
                realtimeOverriddenStatus = .nxtPreMarketLiquidate
                currentStatus = .nxtPreMarketLiquidate
                await onLiquidationTriggered?()
            }
            realtimeOverriddenStatus = .preMarketWait
            currentStatus = .preMarketWait
            
        case "3", "R":
            realtimeOverriddenStatus = .activeTrading
            currentStatus = .activeTrading
            
        case "2":
            if sys.enableAutoLiquidateBeforeClose {
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = seoulTimeZone
                let comps = cal.dateComponents([.hour, .minute], from: notice.timestamp)
                let nowMinutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
                let targetMinutes = sys.autoLiquidateHour * 60 + sys.autoLiquidateMinute
                if nowMinutes >= targetMinutes {
                    realtimeOverriddenStatus = .closingLiquidate
                    currentStatus = .closingLiquidate
                    if !hasTriggeredClosingLiquidationToday {
                        hasTriggeredClosingLiquidationToday = true
                        await onLiquidationTriggered?()
                    }
                }
            }
            
        case "4", "8", "b":
            realtimeOverriddenStatus = .marketClosed
            currentStatus = .marketClosed
            
        case "a", "g", "T", "U":
            if supportsExtended && sys.enableNXTAfterMarket {
                realtimeOverriddenStatus = .nxtAfterMarketTrading
                currentStatus = .nxtAfterMarketTrading
            } else {
                realtimeOverriddenStatus = .marketClosed
                currentStatus = .marketClosed
            }
            
        case "h", "V", "9":
            if supportsExtended && sys.enableNXTAfterMarket && sys.autoLiquidateNXTAfterMarket && !hasTriggeredNXTAfterLiquidationToday {
                hasTriggeredNXTAfterLiquidationToday = true
                realtimeOverriddenStatus = .nxtAfterMarketLiquidate
                currentStatus = .nxtAfterMarketLiquidate
                await onLiquidationTriggered?()
            }
            realtimeOverriddenStatus = .marketClosed
            currentStatus = .marketClosed
            
        default:
            break
        }
    }
    
    /// 외부에서 호출할 수 있는 즉시 상태 판별 메서드
    func evaluateImmediateStatus() {
        if isSimulationOverride {
            self.holidayReason = nil
            self.specialScheduleNotice = nil
            self.currentStatus = .activeTrading
            return
        }
        
        let now = Date()
        if let reason = KRXMarketHolidayCalendar.holidayDescription(for: now) {
            self.holidayReason = reason
            self.specialScheduleNotice = nil
            self.currentStatus = .holidayClosed
            return
        }
        
        self.holidayReason = nil
        if let custom = KRXMarketHolidayCalendar.customTradingSchedule(for: now) {
            self.specialScheduleNotice = "\(custom.reason) (\(custom.formattedTimeRange))"
        } else {
            self.specialScheduleNotice = nil
        }
        
        let todayKey = currentSeoulDateKey(for: now)
        if lastRealtimeDateKey == todayKey, let liveStatus = realtimeOverriddenStatus {
            self.currentStatus = liveStatus
        } else {
            self.currentStatus = computeBootstrapSessionStatus(for: now)
        }
    }
    
    /// 매초 실행되며 0s 실시간 상태와 사용자 설정 청산 시각 도달 여부를 통합 평가하는 루프 메서드
    private func evaluateScheduleTick() async {
        if isSimulationOverride {
            self.holidayReason = nil
            self.specialScheduleNotice = nil
            self.currentStatus = .activeTrading
            return
        }
        
        let now = Date()
        if let reason = KRXMarketHolidayCalendar.holidayDescription(for: now) {
            self.holidayReason = reason
            self.specialScheduleNotice = nil
            self.currentStatus = .holidayClosed
            return
        }
        
        self.holidayReason = nil
        if let custom = KRXMarketHolidayCalendar.customTradingSchedule(for: now) {
            self.specialScheduleNotice = "\(custom.reason) (\(custom.formattedTimeRange))"
        } else {
            self.specialScheduleNotice = nil
        }
        
        let todayKey = currentSeoulDateKey(for: now)
        if lastRealtimeDateKey != todayKey {
            lastRealtimeDateKey = todayKey
            realtimeOverriddenStatus = nil
            isKospiSellSidecarActive = false
            isKosdaqSellSidecarActive = false
            hasTriggeredNXTPreLiquidationToday = false
            hasTriggeredClosingLiquidationToday = false
            hasTriggeredNXTAfterLiquidationToday = false
        }
        
        let baseStatus = realtimeOverriddenStatus ?? computeBootstrapSessionStatus(for: now)
        let nextStatus = applyUserLiquidationWindowOverlay(baseStatus: baseStatus, at: now)
        self.currentStatus = nextStatus
        
        switch nextStatus {
        case .nxtPreMarketTrading, .activeTrading, .nxtAfterMarketTrading:
            break
            
        case .nxtPreMarketLiquidate:
            if !hasTriggeredNXTPreLiquidationToday {
                hasTriggeredNXTPreLiquidationToday = true
                await onLiquidationTriggered?()
            }
            
        case .closingLiquidate:
            if !hasTriggeredClosingLiquidationToday {
                hasTriggeredClosingLiquidationToday = true
                await onLiquidationTriggered?()
            }
            
        case .nxtAfterMarketLiquidate:
            if !hasTriggeredNXTAfterLiquidationToday {
                hasTriggeredNXTAfterLiquidationToday = true
                await onLiquidationTriggered?()
            }
            
        case .preMarketWait, .marketClosed, .holidayClosed:
            break
        }
    }
    
    /// 현재 진행 중인 세션 위에 사용자 설정 일괄 청산 시점(정규장 마감 전·프리마켓 종료 전·애프터마켓 종료 전)을 덧씌우는 헬퍼 메서드
    private func applyUserLiquidationWindowOverlay(baseStatus: MarketSessionStatus, at date: Date) -> MarketSessionStatus {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = seoulTimeZone
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let minutesFromMidnight = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        
        let sys = SystemSettingsStore.current
        let customSchedule = KRXMarketHolidayCalendar.customTradingSchedule(for: date)
        let closeMinutes = customSchedule.map { $0.closeHour * 60 + $0.closeMinute } ?? (15 * 60 + 30)
        let liquidateMinutes = customSchedule.map { $0.liquidateHour * 60 + $0.liquidateMinute }
        ?? (sys.autoLiquidateHour * 60 + sys.autoLiquidateMinute)
        
        if baseStatus == .activeTrading, sys.enableAutoLiquidateBeforeClose {
            if minutesFromMidnight >= liquidateMinutes && minutesFromMidnight < closeMinutes {
                return .closingLiquidate
            }
        }
        
        if baseStatus == .nxtPreMarketTrading, sys.autoLiquidateNXTPreMarket {
            if minutesFromMidnight >= (8 * 60 + 48) && minutesFromMidnight < (8 * 60 + 50) {
                return .nxtPreMarketLiquidate
            }
        }
        
        if baseStatus == .nxtAfterMarketTrading, sys.autoLiquidateNXTAfterMarket {
            if minutesFromMidnight >= (19 * 60 + 58) && minutesFromMidnight < (20 * 60) {
                return .nxtAfterMarketLiquidate
            }
        }
        
        return baseStatus
    }
    
    /// 첫 WebSocket 0s 패킷 수신 전(장중 늦은 접속 직후 등) 초기 부트스트랩 상태 판별 전용 폴백 메서드
    private func computeBootstrapSessionStatus(for date: Date) -> MarketSessionStatus {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = seoulTimeZone
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let minutesFromMidnight = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        
        let sys = SystemSettingsStore.current
        let customSchedule = KRXMarketHolidayCalendar.customTradingSchedule(for: date)
        let openMinutes = customSchedule.map { $0.openHour * 60 + $0.openMinute } ?? (9 * 60)
        let closeMinutes = customSchedule.map { $0.closeHour * 60 + $0.closeMinute } ?? (15 * 60 + 30)
        let supportsExtendedNXT = (sys.exchangeOption == .nxt || sys.exchangeOption == .sor)
        if supportsExtendedNXT && sys.enableNXTPreMarket {
            if minutesFromMidnight >= (8 * 60) && minutesFromMidnight < (8 * 60 + 50) {
                return .nxtPreMarketTrading
            } else if minutesFromMidnight >= (8 * 60 + 50) && minutesFromMidnight < openMinutes {
                return .preMarketWait
            }
        }
        if minutesFromMidnight < openMinutes {
            return .preMarketWait
        } else if minutesFromMidnight < closeMinutes {
            return .activeTrading
        }
        let nxtAfterOpenMinutes = max(closeMinutes + 10, 15 * 60 + 40)
        if supportsExtendedNXT && sys.enableNXTAfterMarket {
            if minutesFromMidnight >= nxtAfterOpenMinutes && minutesFromMidnight < (20 * 60) {
                return .nxtAfterMarketTrading
            }
        }
        return .marketClosed
    }
    /// 서울 시간대(KST) 기준 YYYY-MM-DD 날짜 키를 반환하는 헬퍼 메서드
    private func currentSeoulDateKey(for date: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = seoulTimeZone
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }
}
