// [블럭 1/2]
// ============================================================================
// 파일명: MarketScheduler.swift
// 설명: KRX 휴장일, 단축·지연 개장일, NXT·SOR 프리마켓(08:00~08:50)·애프터마켓(15:40~20:00) 및 정규장 운영 스케줄 관리 모듈
// 변경이력:
// 1. 2026-12-26 00:50, KRX 휴장일 판별, 08:00~08:50 NXT 프리마켓 가동·청산 스케줄 및 09:00~15:30 정규장 상태 관리 구현
// 2. 2026-12-27 13:30, 당일 단축·지연 개장 시각(customTradingSchedule)이 등록되어 있으면 개장·일괄청산·마감 시각을 자동 적용
// 3. 2026-12-27 15:30, NXT 애프터마켓(15:40~20:00) 자동매매 및 19:58 종료 전 자동 일괄 청산 세션 판별 추가
// 4. 2026-12-28 08:13, NXT뿐만 아니라 SOR(최선집행) 거래소 선택 시에도 프리마켓·애프터마켓 세션이 정상 가동되도록 판별 조건 확장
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

/// KST 기준 장 운영 시각과 KRX 휴장일·단축개장일 및 NXT 프리·애프터마켓 세션을 제어하는 스케줄러 클래스
@MainActor
final class MarketScheduler: ObservableObject {
    @Published private(set) var currentStatus: MarketSessionStatus = .preMarketWait
    @Published private(set) var holidayReason: String?
    @Published private(set) var specialScheduleNotice: String?
    
    /// 현재 자동매매 진입이 허용되는 거래 시간대(NXT 프리마켓, 정규장, NXT 애프터마켓)인지 반환하는 계산 프로퍼티
    var isMarketOpen: Bool {
        if isSimulationOverride { return true }
        return currentStatus == .nxtPreMarketTrading
            || currentStatus == .activeTrading
            || currentStatus == .nxtAfterMarketTrading
    }
    
    private let stateActor: TradingStateActor
    private let isSimulationOverride: Bool
    private var timerTask: Task<Void, Never>?
    private var onLiquidationTriggered: (@Sendable () async -> Void)?
    private var hasTriggeredNXTPreLiquidationToday: Bool = false
    private var hasTriggeredClosingLiquidationToday: Bool = false
    private var hasTriggeredNXTAfterLiquidationToday: Bool = false
    private let seoulTimeZone = TimeZone(identifier: "Asia/Seoul")!
    
    init(stateActor: TradingStateActor, isSimulationOverride: Bool = false) {
        self.stateActor = stateActor
        self.isSimulationOverride = isSimulationOverride
        evaluateImmediateStatus()
    }
    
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
    
    func stopMonitoring() {
        timerTask?.cancel()
        timerTask = nil
    }
    // [블럭 2/2]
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
            self.currentStatus = computeSessionStatus(for: now)
        }
        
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
            
            let nextStatus = computeSessionStatus(for: now)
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
                if nextStatus == .preMarketWait {
                    hasTriggeredNXTPreLiquidationToday = false
                    hasTriggeredClosingLiquidationToday = false
                    hasTriggeredNXTAfterLiquidationToday = false
                }
            }
        }
        
        /// 현재 KST 시각과 당일 단축·지연 개장 시각(우선 적용) 또는 시스템 설정 시각을 바탕으로 세션 상태를 계산하는 헬퍼 메서드
        private func computeSessionStatus(for date: Date) -> MarketSessionStatus {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = seoulTimeZone
            let comps = calendar.dateComponents([.hour, .minute], from: date)
            let minutesFromMidnight = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
            
            let sys = SystemSettingsStore.current
            let customSchedule = KRXMarketHolidayCalendar.customTradingSchedule(for: date)
            
            let openMinutes = customSchedule.map { $0.openHour * 60 + $0.openMinute }
                ?? (sys.marketOpenHour * 60 + sys.marketOpenMinute)
            let liquidateMinutes = customSchedule.map { $0.liquidateHour * 60 + $0.liquidateMinute }
                ?? (sys.autoLiquidateHour * 60 + sys.autoLiquidateMinute)
            let closeMinutes = customSchedule.map { $0.closeHour * 60 + $0.closeMinute }
                ?? (sys.marketCloseHour * 60 + sys.marketCloseMinute)
            
            let supportsExtendedNXT = (sys.exchangeOption == .nxt || sys.exchangeOption == .sor)
            
            // 08:00 (480분) ~ 08:50 (530분) NXT 프리마켓 구간 판별
            let nxtPreOpenMinutes = 8 * 60
            let nxtPreLiquidateMinutes = 8 * 60 + 48
            let nxtPreCloseMinutes = 8 * 60 + 50
            
            if supportsExtendedNXT && sys.enableNXTPreMarket {
                if minutesFromMidnight >= nxtPreOpenMinutes && minutesFromMidnight < nxtPreLiquidateMinutes {
                    return .nxtPreMarketTrading
                } else if minutesFromMidnight >= nxtPreLiquidateMinutes && minutesFromMidnight < nxtPreCloseMinutes {
                    return sys.autoLiquidateNXTPreMarket ? .nxtPreMarketLiquidate : .nxtPreMarketTrading
                } else if minutesFromMidnight >= nxtPreCloseMinutes && minutesFromMidnight < openMinutes {
                    return .preMarketWait
                }
            }
            
            if minutesFromMidnight < openMinutes {
                return .preMarketWait
            } else if minutesFromMidnight < liquidateMinutes {
                return .activeTrading
            } else if minutesFromMidnight < closeMinutes {
                return .closingLiquidate
            }
            
            // 15:40 (940분) ~ 20:00 (1200분) NXT 애프터마켓 구간 판별
            let nxtAfterOpenMinutes = max(closeMinutes + 10, 15 * 60 + 40)
            let nxtAfterLiquidateMinutes = 19 * 60 + 58
            let nxtAfterCloseMinutes = 20 * 60
            
            if supportsExtendedNXT && sys.enableNXTAfterMarket {
                if minutesFromMidnight >= nxtAfterOpenMinutes && minutesFromMidnight < nxtAfterLiquidateMinutes {
                    return .nxtAfterMarketTrading
                } else if minutesFromMidnight >= nxtAfterLiquidateMinutes && minutesFromMidnight < nxtAfterCloseMinutes {
                    return sys.autoLiquidateNXTAfterMarket ? .nxtAfterMarketLiquidate : .nxtAfterMarketTrading
                }
            }
            
            return .marketClosed
        }
    }
