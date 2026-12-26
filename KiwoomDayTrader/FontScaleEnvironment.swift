// ============================================================================
// 파일명: FontScaleEnvironment.swift
// 생성일시: 2026-12-25 15:17:00
// 설명: 레티나 디스플레이 환경에서 Command +, -, 0 단축키로 앱 전체 폰트 배율을 실시간 조절하고 SwiftUI 뷰 계층에 전파하는 모듈
// ============================================================================

import SwiftUI
import Combine

/// 앱 전역 폰트 확대·축소 배율을 관리하는 상태 클래스
@MainActor
final class FontScaleManager: ObservableObject {
    @Published private(set) var scale: CGFloat = 1.0
    
    private let minScale: CGFloat = 0.80
    private let maxScale: CGFloat = 1.60
    private let step: CGFloat = 0.10
    
    /// 폰트 배율을 한 단계(10%) 확대하는 메서드
    func zoomIn() {
        let next = min(maxScale, ((scale + step) * 100).rounded() / 100)
        scale = next
    }
    
    /// 폰트 배율을 한 단계(10%) 축소하는 메서드
    func zoomOut() {
        let next = max(minScale, ((scale - step) * 100).rounded() / 100)
        scale = next
    }
    
    /// 폰트 배율을 기본값(1.0배)으로 초기화하는 메서드
    func resetZoom() {
        scale = 1.0
    }
}

/// SwiftUI 환경 변수로 폰트 배율을 전달하기 위한 EnvironmentKey 구조체
private struct AppFontScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1.0
}

extension EnvironmentValues {
    var appFontScale: CGFloat {
        get { self[AppFontScaleKey.self] }
        set { self[AppFontScaleKey.self] = newValue }
    }
}

/// 지정된 기본 포인트 크기에 전역 폰트 배율을 곱해 레티나 대응 벡터 폰트를 반환하는 View 확장
extension View {
    func scaledFont(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default, scale: CGFloat) -> some View {
        self.font(.system(size: size * scale, weight: weight, design: design))
    }
}


