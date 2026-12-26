// ============================================================================
// 파일명: StockSearchItem.swift
// 생성일시: 2026-12-25 23:42:00
// 설명: ka10099 전체 메타데이터, 시가총액 및 코스피·코스닥 각 시장 내 시가총액 순위를 포함하는 종목 검색 모델 모듈
// ============================================================================

import Foundation

/// 종목 검색 및 로컬 DB 저장용 전체 메타데이터 모델
nonisolated struct StockSearchItem: Identifiable, Hashable, Codable, Sendable {
    var id: String { symbol }
    let symbol: String
    let name: String
    let marketType: String
    
    let marketCode: String
    let marketName: String
    let lastPrice: Int
    let listCount: Int
    let marketCap: Int
    let marketCapRank: Int
    let upName: String
    let upSizeName: String
    let companyClassName: String
    let regDay: String
    let state: String
    let orderWarning: String
    let auditInfo: String
    let nxtEnable: String
    
    init(
        symbol: String,
        name: String,
        marketType: String,
        marketCode: String = "",
        marketName: String = "",
        lastPrice: Int = 0,
        listCount: Int = 0,
        marketCap: Int = 0,
        marketCapRank: Int = 0,
        upName: String = "",
        upSizeName: String = "",
        companyClassName: String = "",
        regDay: String = "",
        state: String = "",
        orderWarning: String = "",
        auditInfo: String = "",
        nxtEnable: String = ""
    ) {
        self.symbol = symbol
        self.name = name
        self.marketType = marketType
        self.marketCode = marketCode
        self.marketName = marketName
        self.lastPrice = lastPrice
        self.listCount = listCount
        self.marketCap = marketCap
        self.marketCapRank = marketCapRank
        self.upName = upName
        self.upSizeName = upSizeName
        self.companyClassName = companyClassName
        self.regDay = regDay
        self.state = state
        self.orderWarning = orderWarning
        self.auditInfo = auditInfo
        self.nxtEnable = nxtEnable
    }
    
    /// 관리종목, 거래정지, 투자주의·경고·위험 등 리스크 종목 여부를 판별하는 계산 프로퍼티
    var isRiskyStock: Bool {
        let combined = "\(state) \(orderWarning) \(auditInfo)"
        let riskKeywords = ["관리", "정지", "주의", "경고", "위험", "환기", "불성실"]
        return riskKeywords.contains { combined.contains($0) }
    }
    
    /// 시가총액을 조/억 단위 한글 문자열(예: "1,088조", "4,520억")로 포맷팅하는 계산 프로퍼티
    var formattedMarketCap: String {
        guard marketCap > 0 else { return "-" }
        let eok = marketCap / 100_000_000
        if eok >= 10_000 {
            let jo = eok / 10_000
            let remEok = eok % 10_000
            if remEok >= 1_000 {
                return "\(formatNumber(jo))조 \(formatNumber(remEok))억"
            }
            return "\(formatNumber(jo))조"
        } else if eok > 0 {
            return "\(formatNumber(eok))억"
        } else {
            let man = marketCap / 10_000
            return "\(formatNumber(man))만"
        }
    }
    
    private func formatNumber(_ val: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: val)) ?? "\(val)"
    }
}
