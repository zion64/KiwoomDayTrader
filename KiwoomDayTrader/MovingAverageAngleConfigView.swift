// ============================================================================
// 파일명: MovingAverageAngleConfigView.swift
// 생성일시: 2026-12-26 16:15:00
// 설명: 3·5·20이평선 각도(°) 조건의 기준 분봉(1분봉·3분봉·5분봉, 기본값: 3분봉) 선택 및 체크박스·각도 슬라이더 UI 컴포넌트 모듈
// ============================================================================

import SwiftUI

/// 이동평균선(MA3, MA5, MA20) 기준 분봉 선택 및 기울기 각도(°) 설정 카드 뷰 구조체
struct MovingAverageAngleConfigView: View {
    @Environment(\.appFontScale) private var fontScale
    @Binding var selectedTimeframe: CandleTimeframeOption
    @Binding var useMA3: Bool
    @Binding var angleMA3: Double
    @Binding var useMA5: Bool
    @Binding var angleMA5: Double
    @Binding var useMA20: Bool
    @Binding var angleMA20: Double
    
    private let selectableTimeframes: [CandleTimeframeOption] = [.min1, .min3, .min5]
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("이평선 상승 각도 필터 (°)")
                    .scaledFont(size: 13, weight: .bold, scale: fontScale)
                Spacer()
                Text("\(selectedTimeframe.rawValue) 기준 · 체크 시 AND 적용")
                    .scaledFont(size: 10, weight: .semibold, scale: fontScale)
                    .foregroundColor(.accentColor)
            }
            
            HStack(spacing: 8) {
                Text("기준 분봉:")
                    .scaledFont(size: 11, weight: .semibold, scale: fontScale)
                    .foregroundColor(.secondary)
                
                Picker("기준 분봉", selection: $selectedTimeframe) {
                    ForEach(selectableTimeframes) { tf in
                        Text(tf.rawValue).tag(tf)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
            
            maRow(title: "3이평 (MA3)", isEnabled: $useMA3, angle: $angleMA3)
            Divider()
            maRow(title: "5이평 (MA5)", isEnabled: $useMA5, angle: $angleMA5)
            Divider()
            maRow(title: "20이평 (MA20)", isEnabled: $useMA20, angle: $angleMA20)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
        )
    }
    
    /// 개별 이동평균선 체크박스와 최소 요구 각도 슬라이더 행을 생성하는 헬퍼 메서드
    private func maRow(title: String, isEnabled: Binding<Bool>, angle: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Toggle(isOn: isEnabled) {
                    Text(title)
                        .scaledFont(size: 12, weight: .semibold, scale: fontScale)
                        .foregroundColor(isEnabled.wrappedValue ? .primary : .secondary)
                }
                .toggleStyle(.checkbox)
                
                Spacer()
                
                Text(String(format: "%+.0f° 이상", angle.wrappedValue))
                    .scaledFont(size: 12, weight: .bold, design: .monospaced, scale: fontScale)
                    .foregroundColor(isEnabled.wrappedValue ? .accentColor : .secondary)
            }
            
            Slider(value: angle, in: -45.0...60.0, step: 1.0)
                .disabled(!isEnabled.wrappedValue)
                .opacity(isEnabled.wrappedValue ? 1.0 : 0.45)
        }
    }
}
