// ============================================================================
// 파일명: StrategyPresetSectionView.swift
// 생성일시: 2026-12-25 17:45:00
// 설명: 저장된 전략 프리셋 목록을 드롭다운으로 불러오거나 현재 설정을 새 프리셋 이름으로 저장·삭제하는 UI 컴포넌트 모듈
// ============================================================================

import SwiftUI

/// 전략 프리셋 선택, 저장 및 삭제 섹션 뷰 구조체
struct StrategyPresetSectionView: View {
    @Environment(\.appFontScale) private var fontScale
    @ObservedObject var viewModel: TradingDashboardViewModel
    @State private var newPresetName: String = ""
    @State private var showSaveField: Bool = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("전략 프리셋 관리")
                    .scaledFont(size: 14, weight: .bold, scale: fontScale)
                Spacer()
                Button {
                    showSaveField.toggle()
                } label: {
                    Label(showSaveField ? "닫기" : "현재 설정 저장", systemImage: showSaveField ? "xmark" : "plus.circle")
                        .scaledFont(size: 11, weight: .medium, scale: fontScale)
                }
                .buttonStyle(.bordered)
            }
            
            HStack(spacing: 8) {
                Picker("프리셋 선택", selection: $viewModel.selectedPresetID) {
                    ForEach(viewModel.savedPresets) { preset in
                        Text(preset.name).tag(preset.id)
                    }
                }
                .labelsHidden()
                .onChange(of: viewModel.selectedPresetID) { _, newID in
                    viewModel.applyPreset(id: newID)
                }
                
                if !viewModel.isDefaultPreset(id: viewModel.selectedPresetID) {
                    Button {
                        viewModel.deletePreset(id: viewModel.selectedPresetID)
                    } label: {
                        Image(systemName: "trash")
                            .foregroundColor(.red)
                    }
                    .buttonStyle(.bordered)
                    .help("선택한 사용자 프리셋 삭제")
                }
            }
            
            if showSaveField {
                HStack(spacing: 6) {
                    TextField("새 프리셋 이름 (예: 오전장 20분봉 돌파)", text: $newPresetName)
                        .scaledFont(size: 12, scale: fontScale)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            saveNewPreset()
                        }
                    
                    Button("저장") {
                        saveNewPreset()
                    }
                    .scaledFont(size: 12, weight: .semibold, scale: fontScale)
                    .buttonStyle(.borderedProminent)
                    .disabled(newPresetName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
    
    /// 입력된 이름으로 현재 전략 파라미터 전체를 새 프리셋으로 저장하는 내부 헬퍼 메서드
    private func saveNewPreset() {
        let trimmed = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        viewModel.saveCurrentAsPreset(name: trimmed)
        newPresetName = ""
        showSaveField = false
    }
}
