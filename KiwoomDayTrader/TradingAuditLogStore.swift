// [TradingAuditLogStore.swift - 블럭 1/2]
// ============================================================================
// 파일명: TradingAuditLogStore.swift
// 설명: 주문·체결·오류·긴급정지 등 핵심 감사 로그만 전용 SwiftData 스토어(TradingAuditLogsV1.store)에 백그라운드 비동기 저장하는 모듈
// 변경이력:
// 1. 2026-12-27 23:38, 핵심 감사 이벤트 선별 저장용 SwiftData 엔티티(TradingAuditLogEntity) 및 백그라운드 @ModelActor 구현
// 2. 2026-12-30 07:28, 컨테이너 초기화 시 try! 크래시 제거 및 저장 오류 OSLog 기록 보강
// 3. 2026-12-31 11:50, 복원 로그 조회 시 원래 이벤트 발생일시(item.timestamp)를 TradingLogEntry.timestamp에 직접 전달하도록 통일
// 4. 2027-01-02 12:42, Copilot, 저장 실패를 감사 기록 호출자에게 전달하고 오류 출력 마스킹 적용
// ============================================================================

import Foundation
import SwiftData

/// 전용 SwiftData 스토어(TradingAuditLogsV1.store)에 영구 보관되는 핵심 감사 로그 엔티티 모델
@Model
final class TradingAuditLogEntity {
    @Attribute(.unique) var logIDString: String
    var timestamp: Date
    var dateKeyKST: String
    var levelRaw: String
    var symbol: String
    var stockName: String
    var message: String
    var isSimulation: Bool
    
    init(
        logIDString: String,
        timestamp: Date,
        dateKeyKST: String,
        levelRaw: String,
        symbol: String,
        stockName: String,
        message: String,
        isSimulation: Bool
    ) {
        self.logIDString = logIDString
        self.timestamp = timestamp
        self.dateKeyKST = dateKeyKST
        self.levelRaw = levelRaw
        self.symbol = symbol
        self.stockName = stockName
        self.message = message
        self.isSimulation = isSimulation
    }
}

/// 백그라운드 스레드에서 전용 SwiftData 스토어에 핵심 로그를 비동기 기록·조회·정리하는 ModelActor
@ModelActor
actor TradingAuditLogStoreActor {
    private static let logger = OSLogSink()
    
    private static let sharedStorage: (store: TradingAuditLogStoreActor, isPersistent: Bool) = {
        let schema = Schema([TradingAuditLogEntity.self])
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? FileManager.default.temporaryDirectory
        let dirURL = appSupport.appendingPathComponent("KiwoomDayTrader", isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        let storeURL = dirURL.appendingPathComponent("TradingAuditLogsV1.store")
        
        let config = ModelConfiguration("TradingAuditLogsV1", schema: schema, url: storeURL)
        let container: ModelContainer
        let isPersistent: Bool
        do {
            container = try ModelContainer(for: schema, configurations: [config])
            isPersistent = true
        } catch {
            logger.write(level: .critical, category: .audit, message: "감사 로그 디스크 스토어 열기 실패 -> 인메모리 폴백 전환: \(error.localizedDescription)")
            isPersistent = false
            let fallback = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            if let memContainer = try? ModelContainer(for: schema, configurations: [fallback]) {
                container = memContainer
            } else {
                container = try! ModelContainer(for: Schema([]))
            }
        }
        return (TradingAuditLogStoreActor(modelContainer: container), isPersistent)
    }()
    static var shared: TradingAuditLogStoreActor { sharedStorage.store }
    static var isPersistent: Bool { sharedStorage.isPersistent }
    
    /// 전용 감사 로그 SwiftData 스토어 파일 경로를 반환하는 헬퍼 메서드
    nonisolated static func storeFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("KiwoomDayTrader", isDirectory: true)
            .appendingPathComponent("TradingAuditLogsV1.store")
    }
    // [TradingAuditLogStore.swift - 블럭 2/2]
    /// 핵심 감사 로그 1건을 백그라운드 컨텍스트에 영구 저장하는 메서드
    func appendAuditLog(
        id: UUID,
        timestamp: Date,
        levelRaw: String,
        symbol: String?,
        stockName: String,
        message: String,
        isSimulation: Bool
    ) -> Bool {
        let dateKey = Self.formatKSTDate(timestamp)
        let entity = TradingAuditLogEntity(
            logIDString: id.uuidString,
            timestamp: timestamp,
            dateKeyKST: dateKey,
            levelRaw: levelRaw,
            symbol: symbol ?? "-",
            stockName: stockName,
            message: message,
            isSimulation: isSimulation
        )
        modelContext.insert(entity)
        do {
            try modelContext.save()
            return true
        } catch {
            modelContext.rollback()
            Self.logger.write(level: .critical, category: .audit, message: "감사 로그 저장 실패: \(error.localizedDescription)")
            return false
        }
    }
    
    /// 저장된 최근 핵심 감사 로그를 최신순으로 조회하며 원래 발생일시(item.timestamp)를 그대로 복원하는 메서드
    func fetchRecentAuditLogs(limit: Int = 300) -> [TradingLogEntry] {
        var descriptor = FetchDescriptor<TradingAuditLogEntity>(
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        let entities: [TradingAuditLogEntity]
        do {
            entities = try modelContext.fetch(descriptor)
        } catch {
            Self.logger.write(level: .critical, category: .audit, message: "감사 로그 복원 실패: \(error.localizedDescription)")
            return []
        }
        
        return entities.map { item in
            let components = item.levelRaw.split(separator: "|", maxSplits: 1)
            let level = TradingLogEntry.Level(rawValue: components.first.map(String.init) ?? "") ?? .info
            let severity = components.count == 2 ? DiagnosticLogLevel(rawValue: String(components[1])) : nil
            let sym: String? = (item.symbol == "-" || item.symbol.isEmpty) ? nil : item.symbol
            let restoredUUID = UUID(uuidString: item.logIDString) ?? UUID()
            return TradingLogEntry(
                id: restoredUUID,
                timestamp: item.timestamp,
                level: level,
                diagnosticLevel: severity,
                symbol: sym,
                message: "[복원] \(item.message)",
                isRestoredAuditLog: true
            )
        }
    }
    
    /// 보관 기간(기본 30일)이 지난 오래된 감사 로그를 자동 삭제하여 DB 용량을 관리하는 메서드
    func purgeOldLogs(olderThanDays days: Int = 30) {
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        let descriptor = FetchDescriptor<TradingAuditLogEntity>(
            predicate: #Predicate<TradingAuditLogEntity> { $0.timestamp < cutoff }
        )
        do {
            let oldRecords = try modelContext.fetch(descriptor)
            guard !oldRecords.isEmpty else { return }
            for record in oldRecords {
                modelContext.delete(record)
            }
            try modelContext.save()
        } catch {
            Self.logger.write(level: .critical, category: .audit, message: "만료 감사 로그 정리 실패: \(error.localizedDescription)")
        }
    }
    
    private static func formatKSTDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
