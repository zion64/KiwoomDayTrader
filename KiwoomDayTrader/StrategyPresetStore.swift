// ============================================================================
// 파일명: StrategyPresetStore.swift
// 생성일시: 2026-12-25 20:24:00
// 설명: 사용자 정의 전략 프리셋 목록을 로컬 UserDefaults에 영구 저장·조회·삭제하는 저장소 모듈
// ============================================================================

import Foundation

/// 로컬 전략 프리셋 영구 저장소 구조체
nonisolated struct StrategyPresetStore: Sendable {
    private let storageKey = "com.kiwoomdaytrader.strategy.presets.v2"
    
    /// 저장된 프리셋 목록을 불러오며, 최초 실행 시 기본 프리셋 3종을 반환하는 메서드
    func loadPresets() -> [StrategyPreset] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([StrategyPreset].self, from: data),
              !decoded.isEmpty else {
            return StrategyPreset.defaultPresets
        }
        return decoded
    }
    
    /// 프리셋 배열을 JSON으로 인코딩하여 로컬에 영구 저장하는 메서드
    func savePresets(_ presets: [StrategyPreset]) {
        if let encoded = try? JSONEncoder().encode(presets) {
            UserDefaults.standard.set(encoded, forKey: storageKey)
        }
    }
}
