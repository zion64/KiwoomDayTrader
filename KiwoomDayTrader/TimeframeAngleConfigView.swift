// ============================================================================
// 파일명: TimeframeAngleConfigView.swift
// 생성일시: 2026-12-25 17:17:00
// 설명: 1분봉, 3분봉, 5분봉, 20분봉을 각각 체크박스로 선택 지정하고 분봉별 최소 우상향 각도(°)를 개별 조절하는 UI 컴포넌트 모듈
// ============================================================================

import SwiftUI

/// 다중 분봉(1분·3분·5분·20분봉) 개별 선택 및 추세 각도 설정 뷰 구조체
struct TimeframeAngleConfigView: View {
    @Environment(\.appFontScale) private var fontScale
    @Binding var use1Min: Bool
    @Binding var angle1Min: Double
    @Binding var use3Min: Bool
    @Binding var angle3Min: Double
    @Binding var use5Min: Bool
    @Binding var angle5Min: Double
    @Binding var use20Min: Bool
    @Binding var angle20Min: Double
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("분봉별 우상향 추세 각도 필터 (선택 지정)")
                .scaledFont(size: 12, weight: .bold, scale: fontScale)
                .foregroundColor(.secondary)
            
            timeframeRow(label: "1분봉", isEnabled: $use1Min, angle: $angle1Min)
            timeframeRow(label: "3분봉", isEnabled: $use3Min, angle: $angle3Min)
            timeframeRow(label: "5분봉", isEnabled: $use5Min, angle: $angle5Min)
            timeframeRow(label: "20분봉", isEnabled: $use20Min, angle: $angle20Min)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
        )
    }
    
    /// 개별 분봉 체크박스 및 각도 슬라이더 행을 생성하는 헬퍼 메서드
    private func timeframeRow(
        label: String,
        isEnabled: Binding<Bool>,
        angle: Binding<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Toggle(isOn: isEnabled) {
                    Text(label)
                        .scaledFont(size: 12, weight: .semibold, scale: fontScale)
                }
                .toggleStyle(.checkbox)
                
                Spacer()
                
                Text(isEnabled.wrappedValue ? String(format: "%.0f ° 이상", angle.wrappedValue) : "사용 안 함")
                    .scaledFont(size: 11, weight: .bold, design: .monospaced, scale: fontScale)
                    .foregroundColor(isEnabled.wrappedValue ? .accentColor : .secondary)
            }
            
            if isEnabled.wrappedValue {
                Slider(value: angle, in: 0.0...45.0, step: 1.0)
            }
        }
    }
}
