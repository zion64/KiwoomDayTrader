// ============================================================================
// 파일명: TradeJournalExporter.swift
// 생성일시: 2026-12-25 15:46:00
// 설명: 당일 체결 내역과 실현손익 요약을 UTF-8 BOM CSV 파일로 생성하여 로컬 문서 폴더에 자동 저장하는 인프라 모듈
// ============================================================================

import Foundation

/// 로컬 CSV 매매 일지 생성 및 파일 저장 액터
actor TradeJournalExporter {
    private let fileManager: FileManager
    private let folderName: String
    
    init(
        fileManager: FileManager = .default,
        folderName: String = "KiwoomDayTrader_Journals"
    ) {
        self.fileManager = fileManager
        self.folderName = folderName
    }
    
    /// 당일 체결 내역 배열을 CSV 문자열로 변환하여 로컬 문서 폴더에 저장하고 저장된 파일 URL을 반환하는 메서드
    func exportToCSV(records: [TradeExecutionRecord], isSimulation: Bool) throws -> URL {
        let directoryURL = try resolveJournalDirectory()
        let fileName = buildFileName(isSimulation: isSimulation)
        let fileURL = directoryURL.appendingPathComponent(fileName)
        
        let csvContent = buildCSVContent(from: records)
        guard let data = csvContent.data(using: .utf8) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        
        try data.write(to: fileURL, options: .atomic)
        return fileURL
    }
    
    /// 저장 경로(~/Documents/KiwoomDayTrader_Journals)를 확인하고 없으면 생성하는 내부 메서드
    private func resolveJournalDirectory() throws -> URL {
        guard let docsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        let targetDir = docsURL.appendingPathComponent(folderName, isDirectory: true)
        if !fileManager.fileExists(atPath: targetDir.path) {
            try fileManager.createDirectory(at: targetDir, withIntermediateDirectories: true)
        }
        return targetDir
    }
    
    /// 날짜 및 실전/시뮬레이션 구분이 포함된 CSV 파일명을 생성하는 내부 메서드
    private func buildFileName(isSimulation: Bool) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HHmmss"
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        let stamp = formatter.string(from: Date())
        let prefix = isSimulation ? "SIM_TradeJournal" : "LIVE_TradeJournal"
        return "\(prefix)_\(stamp).csv"
    }
    
    /// 헤더, 개별 체결 행, 그리고 당일 승률·손익비 요약 행이 포함된 UTF-8 BOM CSV 본문을 조립하는 내부 메서드
    private func buildCSVContent(from records: [TradeExecutionRecord]) -> String {
        let bom = "\u{FEFF}"
        var lines: [String] = []
        
        lines.append("체결시각,종목코드,종목명,매매구분,체결수량,체결단가,매입평균단가,실현손익(세후추정),수익률(%),판단사유")
        
        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        timeFormatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        
        var closedTradeCount = 0
        var winTradeCount = 0
        var totalRealizedPnL = 0
        
        for record in records {
            let timeStr = timeFormatter.string(from: record.timestamp)
            let sideStr = record.side == .buy ? "매수" : "매도"
            let avgPriceStr = record.entryAveragePrice.map { String($0) } ?? ""
            let pnlStr = record.realizedPnL.map { String($0) } ?? ""
            let rateStr = record.realizedReturnRate.map { String(format: "%.2f", $0) } ?? ""
            let escapedReason = "\"\(record.reason.replacingOccurrences(of: "\"", with: "\"\""))\""
            
            if record.side == .sell, let pnl = record.realizedPnL {
                closedTradeCount += 1
                totalRealizedPnL += pnl
                if pnl > 0 {
                    winTradeCount += 1
                }
            }
            
            let row = [
                timeStr,
                record.symbol,
                record.stockName,
                sideStr,
                String(record.quantity),
                String(record.price),
                avgPriceStr,
                pnlStr,
                rateStr,
                escapedReason
            ].joined(separator: ",")
            
            lines.append(row)
        }
        
        lines.append("")
        let winRate = closedTradeCount > 0 ? (Double(winTradeCount) / Double(closedTradeCount)) * 100.0 : 0.0
        lines.append("당일요약,청산횟수:\(closedTradeCount)건,승리횟수:\(winTradeCount)건,승률:\(String(format: "%.1f%%", winRate)),누적실현손익:\(totalRealizedPnL)원,,,,,")
        
        return bom + lines.joined(separator: "\n")
    }
}
