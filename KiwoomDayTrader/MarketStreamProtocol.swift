// [MarketStreamProtocol.swift - 블럭 1/1]
// ============================================================================
// 파일명: MarketStreamProtocol.swift
// 설명: 실시간 시세(체결·10호가), 주문체결·잔고 통보(00/04), 업종지수(0J), 주식종목정보(0g) 및 장시작시간·사이드카(0s) 비동기 스트림 프로토콜 모듈
// 변경이력:
// 1. 2026-12-25 14:38, 실시간 시세 스트리밍 추상화 프로토콜 초기 정의
// 2. 2026-12-27 09:58, 실시간 주문체결·잔고 통보 모델(OrderExecutionNotice) 및 executionNoticeStream() 규약 추가
// 3. 2026-12-27 10:52, WebSocket 실시간 업종지수 스트림 모델(SectorIndexTick) 및 sectorIndexStream() 규약 추가
// 4. 2026-12-29 09:05, 키움 실시간 주식종목정보(0g) 기준가(307)·상하한가(305/306)·증거금율(382)·종목정보(370) 모델 및 스트림 규약 추가
// 5. 2026-12-29 18:46, 키움 실시간 장시작시간(0s: 장운영구분 215 · 체결시간 20 · 장시작예상잔여시간 214) 모델 및 marketSessionNoticeStream() 규약 추가
// ============================================================================

import Foundation

/// WebSocket 실시간 주문체결(00) 및 잔고(04) 통보 스냅샷 모델 구조체
nonisolated struct OrderExecutionNotice: Sendable {
    let noticeType: String
    let orderNumber: String
    let symbol: String
    let stockName: String
    let side: OrderRequest.Side?
    let filledQuantity: Int
    let filledPrice: Int
    let holdingQuantity: Int?
    let averageBuyPrice: Int?
    let availableDeposit: Int?
    let timestamp: Date
}

/// WebSocket 실시간 업종지수(0J: 코스피 001 · 코스닥 101 · 코스피200 201) 스냅샷 모델 구조체
nonisolated struct SectorIndexTick: Sendable {
    let sectorCode: String
    let price: Double
    let change: Double
    let changePercent: Double
    let timestamp: Date
}

/// WebSocket 실시간 주식종목정보(0g) 기준가(307)·상하한가(305/306)·증거금율(382)·종목정보(370) 스냅샷 모델 구조체
nonisolated struct SymbolReferenceInfoTick: Sendable, Equatable {
    let symbol: String
    let basePrice: Int
    let upperLimitPrice: Int
    let lowerLimitPrice: Int
    let marginRateText: String
    let stockStatusNote: String
    let timestamp: Date
    
    /// 증거금율 100%(증100) 또는 신용한도초과 여부 판별 계산 프로퍼티
    var isMargin100Percent: Bool {
        let rateDigits = marginRateText.filter { $0.isNumber }
        if rateDigits == "100" { return true }
        return stockStatusNote.contains("증100")
    }
    
    /// 관리·주의·경고·위험·거래정지 등 실시간 시장 조치 경고 사유를 반환하는 계산 프로퍼티
    var realtimeRestrictionReason: String? {
        let note = stockStatusNote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { return nil }
        let keywords = ["관리", "정지", "위험", "경고", "주의", "환기", "정리"]
        for kw in keywords where note.contains(kw) {
            return "실시간 종목조치(" + note + ")"
        }
        return nil
    }
}

/// WebSocket 실시간 장시작시간(0s: 장운영구분 215 · 체결시간 20 · 장시작예상잔여시간 214) 이벤트 모델 구조체
nonisolated struct MarketSessionNotice: Sendable, Equatable {
    let operationCode: String
    let eventTimeHHMMSS: String
    let remainingTimeHHMMSS: String
    let timestamp: Date
    
    /// 키움 0s 장운영구분 코드(215)에 대응하는 한글 상태 설명을 반환하는 계산 프로퍼티
    var displayDescription: String {
        switch operationCode {
        case "0": return "정규장 시작 전 알림 (잔여 " + formattedRemaining + ")"
        case "2": return "정규장 마감 전 알림 (잔여 " + formattedRemaining + ")"
        case "3": return "정규장 시작 (09:00)"
        case "4": return "정규장 마감 (15:30)"
        case "8": return "정규장 마감 확정"
        case "9": return "전체 장 마감"
        case "a": return "시간외 종가매매 시작"
        case "b": return "시간외 종가매매 종료"
        case "g": return "KRX 애프터마켓 시작"
        case "h": return "KRX 애프터마켓 종료"
        case "P": return "NXT 프리마켓 시작"
        case "Q": return "NXT 프리마켓 종료"
        case "R": return "NXT 메인마켓 시작"
        case "S": return "NXT 메인마켓 종료"
        case "T": return "NXT 애프터마켓 단일가 시작"
        case "U": return "NXT 애프터마켓 시작"
        case "V": return "NXT 애프터마켓 종료"
        case "G": return "🚨 코스피 매도 사이드카 발동"
        case "H": return "코스피 매수 사이드카 발동"
        case "I": return "🚨 코스닥 매도 사이드카 발동"
        case "J": return "코스닥 매수 사이드카 발동"
        case "X": return "✅ 코스피 사이드카 해제"
        case "Y": return "✅ 코스닥 사이드카 해제"
        default: return "장운영구분 알림(" + operationCode + ")"
        }
    }
    
    /// HHmmss 문자열을 HH:mm:ss 형식으로 보기 좋게 변환하는 헬퍼 계산 프로퍼티
    private var formattedRemaining: String {
        let digits = remainingTimeHHMMSS.filter { $0.isNumber }
        guard digits.count == 6 else { return remainingTimeHHMMSS }
        let h = digits.prefix(2)
        let m = digits.dropFirst(2).prefix(2)
        let s = digits.suffix(2)
        return h + ":" + m + ":" + s
    }
}

/// 실시간 시세·주문체결·업종지수·주식종목정보·장시작시간 스트리밍 추상화 프로토콜
protocol MarketStreamProtocol: Sendable {
    /// WebSocket 서버에 연결하고 실시간 틱 데이터 비동기 스트림을 반환하는 메서드
    func connectAndStream() async -> AsyncStream<MarketTickSnapshot>
    
    /// 실시간 주문체결(00)·잔고(04) 통보 비동기 스트림을 반환하는 메서드
    func executionNoticeStream() async -> AsyncStream<OrderExecutionNotice>
    
    /// 실시간 업종지수(0J) 비동기 스트림을 반환하는 메서드
    func sectorIndexStream() async -> AsyncStream<SectorIndexTick>
    
    /// 실시간 주식종목정보(0g: 기준가·상하한가·증거금율·종목정보) 비동기 스트림을 반환하는 메서드
    func symbolReferenceInfoStream() async -> AsyncStream<SymbolReferenceInfoTick>
    
    /// 실시간 장시작시간(0s: 장운영구분·사이드카·잔여시간) 비동기 스트림을 반환하는 메서드
    func marketSessionNoticeStream() async -> AsyncStream<MarketSessionNotice>
    
    /// 실시간 시세를 수신할 관심종목 바스켓 리스트를 구독 요청하는 메서드
    func subscribe(symbols: [String]) async throws
    
    /// WebSocket 연결을 안전하게 종료하는 메서드
    func disconnect() async
}

/// 시뮬레이션 등 0g·0s 스트림이 불필요한 구현체를 위한 기본 비어있는 스트림 확장
extension MarketStreamProtocol {
    /// 기본 빈 주식종목정보(0g) 비동기 스트림을 반환하는 프로토콜 기본 구현 메서드
    func symbolReferenceInfoStream() async -> AsyncStream<SymbolReferenceInfoTick> {
        let (stream, _) = AsyncStream<SymbolReferenceInfoTick>.makeStream()
        return stream
    }
    
    /// 기본 빈 장시작시간(0s) 비동기 스트림을 반환하는 프로토콜 기본 구현 메서드
    func marketSessionNoticeStream() async -> AsyncStream<MarketSessionNotice> {
        let (stream, _) = AsyncStream<MarketSessionNotice>.makeStream()
        return stream
    }
}
