// ============================================================================
// 파일명: StockSearchItem.swift
// 설명: ka10099 전체 메타데이터, 시가총액, 시가총액 순위 및 관리·투자위험·스팩(SPAC) 자동 차단 판별 모델 모듈
// 변경이력:
// 1. 2026-12-25 23:42, ka10099 전체 메타데이터, 시가총액 및 시장 내 시가총액 순위 포함
// 2. 2026-12-26 18:45, 관리·투자위험·스팩(SPAC)·정리매매 종목 자동매매 진입 차단 판별(autoTradeBlockReason) 추가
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
    
    /// 스팩(SPAC·기업인수목적) 종목 여부를 판별하는 계산 프로퍼티
    var isSPACStock: Bool {
        let upperName = name.uppercased()
        let combined = "\(upperName) \(companyClassName.uppercased())"
        return combined.contains("스팩") || combined.contains("SPAC") || combined.contains("기업인수목적")
    }
    
    /// 관리종목, 거래정지, 투자주의·경고·위험, 스팩(SPAC) 등 자동매매 신규 진입 차단 여부를 판별하는 계산 프로퍼티
    var isRiskyStock: Bool {
        return autoTradeBlockReason != nil
    }
    
    /// 자동매매 신규 매수 차단 대상일 경우 구체적인 차단 사유 문자열을 반환하고, 정상 종목이면 nil을 반환하는 프로퍼티
    var autoTradeBlockReason: String? {
        if isSPACStock {
            return "스팩(SPAC) 종목"
        }
        let combined = "\(state) \(orderWarning) \(auditInfo)"
        let riskRules: [(keyword: String, label: String)] = [
            ("정리매매", "정리매매 종목"),
            ("거래정지", "거래정지 종목"),
            ("정지", "매매거래 정지 종목"),
            ("관리", "관리종목"),
            ("투자위험", "투자위험 종목"),
            ("위험", "투자위험 지정 종목"),
            ("투자경고", "투자경고 종목"),
            ("경고", "투자경고 지정 종목"),
            ("투자주의", "투자주의 종목"),
            ("주의", "투자주의 지정 종목"),
            ("환기", "투자주의환기종목"),
            ("불성실", "불성실공시법인")
        ]
        for rule in riskRules where combined.contains(rule.keyword) {
            return rule.label
        }
        return nil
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
