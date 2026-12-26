// ============================================================================
// 파일명: TradeJournalExporter.swift
// 설명: 당일 체결 내역 CSV 저장 및 저장된 과거 CSV 매매일지 통합 불러오기 인프라 모듈
// 변경이력:
// 1. 2026-12-25 15:46, 당일 체결 내역과 실현손익 요약을 UTF-8 BOM CSV 파일로 자동 저장
// 2. 2026-12-26 19:08, 저장 폴더의 누적 CSV 매매일지를 파싱해 정량 성과 분석용으로 복원하는 loadHistoricalRecords 추가
// 3. 2026-12-26 19:15, TradeExecutionRecord.side의 실제 타입인 OrderRequest.Side로 타입 지정 수정
// ============================================================================

import Foundation

/// 로컬 CSV 매매 일지 생성, 파일 저장 및 누적 일지 파싱 액터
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
    
    /// 저장 폴더(~/Documents/KiwoomDayTrader_Journals) 내 누적 CSV 파일들을 읽어 체결 기록 배열로 복원하는 메서드
    func loadHistoricalRecords(isSimulationMode: Bool) -> (records: [TradeExecutionRecord], fileCount: Int) {
        guard let directoryURL = try? resolveJournalDirectory(),
              let files = try? fileManager.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil) else {
            return ([], 0)
        }
        
        let targetPrefix = isSimulationMode ? "SIM_TradeJournal_" : "LIVE_TradeJournal_"
        let csvFiles = files
            .filter { $0.pathExtension.lowercased() == "csv" && $0.lastPathComponent.hasPrefix(targetPrefix) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        
        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        timeFormatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        
        var loadedRecords: [TradeExecutionRecord] = []
        
        for fileURL in csvFiles {
            guard let rawText = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            let cleanedText = rawText.replacingOccurrences(of: "\u{FEFF}", with: "")
            let lines = cleanedText.components(separatedBy: .newlines)
            
            for line in lines.dropFirst() {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, !trimmed.hasPrefix("당일요약") else { continue }
                
                let cols = parseCSVLine(trimmed)
                guard cols.count >= 6 else { continue }
                
                let timestamp = timeFormatter.date(from: cols[0]) ?? Date()
                let symbol = cols[1]
                let stockName = cols[2]
                let side: OrderRequest.Side = (cols[3] == "매수") ? .buy : .sell
                let quantity = Int(cols[4]) ?? 0
                let price = Int(cols[5]) ?? 0
                guard !symbol.isEmpty, quantity > 0, price > 0 else { continue }
                
                let entryAvg = cols.count >= 7 ? Int(cols[6]) : nil
                let realizedPnL = cols.count >= 8 ? Int(cols[7]) : nil
                let realizedRate = cols.count >= 9 ? Double(cols[8]) : nil
                let reason = cols.count >= 10 ? cols[9] : ""
                
                let record = TradeExecutionRecord(
                    timestamp: timestamp,
                    symbol: symbol,
                    stockName: stockName,
                    side: side,
                    quantity: quantity,
                    price: price,
                    entryAveragePrice: entryAvg,
                    realizedPnL: realizedPnL,
                    realizedReturnRate: realizedRate,
                    reason: reason
                )
                loadedRecords.append(record)
            }
        }
        
        return (loadedRecords.sorted { $0.timestamp < $1.timestamp }, csvFiles.count)
    }
    
    /// 큰따옴표로 감싸진 사유 컬럼 내 쉼표를 안전하게 분리하는 CSV 라인 파서
    private func parseCSVLine(_ line: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        let chars = Array(line)
        var i = 0
        
        while i < chars.count {
            let ch = chars[i]
            if ch == "\"" {
                if inQuotes, i + 1 < chars.count, chars[i + 1] == "\"" {
                    current.append("\"")
                    i += 1
                } else {
                    inQuotes.toggle()
                }
            } else if ch == "," && !inQuotes {
                result.append(current)
                current = ""
            } else {
                current.append(ch)
            }
            i += 1
        }
        result.append(current)
        return result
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
