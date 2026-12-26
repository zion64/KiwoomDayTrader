// ============================================================================
// 파일명: TradingExchangeOption.swift
// 생성일시: 2026-12-25 21:00:00
// 설명: 한국거래소(KRX), 대체거래소 넥스트레이드(NXT) 및 스마트 최선집행(SOR) 거래소 구분과 API별 파라미터 변환 모델 모듈
// ============================================================================

import Foundation

/// 국내주식 주문 및 시세 조회 대상 거래소 구분 열거형
nonisolated enum TradingExchangeOption: String, CaseIterable, Identifiable, Codable, Sendable {
    case krx = "KRX"
    case nxt = "NXT"
    case sor = "SOR"
    
    var id: String { rawValue }
    
    /// UI 표시용 상세 명칭을 반환하는 계산 프로퍼티
    var displayName: String {
        switch self {
        case .krx: return "KRX (한국거래소)"
        case .nxt: return "NXT (넥스트레이드)"
        case .sor: return "SOR (최선집행)"
        }
    }
    
    /// 주식 주문 API(kt10000, kt10001, kt10003)용 국내거래소구분(dmst_stex_tp) 값을 반환하는 계산 프로퍼티
    var kiwoomExchangeParam: String {
        return rawValue
    }
    
    /// 계좌평가현황 API(kt00004)용 국내거래소구분(허용값: KRX, NXT) 값을 반환하는 계산 프로퍼티
    var kiwoomAccountExchangeParam: String {
        switch self {
        case .krx, .sor:
            return "KRX"
        case .nxt:
            return "NXT"
        }
    }
    
    /// 시세·분봉차트 조회(ka10080, ka10001) 시 거래소 구분에 맞는 키움 종목코드(NXT의 경우 _NX 접미사)로 변환하는 메서드
    func formatChartSymbol(_ rawSymbol: String) -> String {
        let base = rawSymbol
            .replacingOccurrences(of: "A", with: "")
            .replacingOccurrences(of: "_NX", with: "")
            .replacingOccurrences(of: "_AL", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        switch self {
        case .krx, .sor:
            return base
        case .nxt:
            return "\(base)_NX"
        }
    }
}
