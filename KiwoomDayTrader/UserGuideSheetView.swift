// ============================================================================
// 파일명: UserGuideSheetView.swift
// 생성일시: 2026-12-26 00:42:00
// 설명: 데이 트레이딩 비즈니스 관점에서 앱의 전체 기능, 매매 전략 원리, 리스크 통제 및 실전 운영 절차를 안내하는 사용자 가이드 뷰 모듈
// ============================================================================

import SwiftUI

/// 비즈니스 실무 관점의 7개 사용자 가이드 챕터 열거형
private enum UserGuideChapter: String, CaseIterable, Identifiable {
    case quickStart = "1. 서비스 개요 및 시작하기"
    case marketAndDB = "2. 거래소 · 전 종목 DB · 바스켓"
    case strategyAlgorithms = "3. 핵심 매매 전략 알고리즘"
    case sentimentAndDefense = "4. 매매심리 · 공매도 방어 필터"
    case riskAndCapital = "5. 자금 통제 및 비상 안전장치"
    case monitoringAndJournal = "6. 실시간 차트 · 매매 일지 분석"
    case dailySOP = "7. 개장 전~마감 표준 운영 절차"
    
    var id: String { rawValue }
    
    var iconName: String {
        switch self {
        case .quickStart: return "sparkles"
        case .marketAndDB: return "building.columns"
        case .strategyAlgorithms: return "waveform.path.ecg"
        case .sentimentAndDefense: return "shield.checkered"
        case .riskAndCapital: return "lock.shield"
        case .monitoringAndJournal: return "chart.xyaxis.line"
        case .dailySOP: return "clock.badge.checkmark"
        }
    }
}

/// 상단 메뉴바 [도움말]에서 호출되는 사용자 가이드 모달 시트 뷰 구조체
struct UserGuideSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appFontScale) private var fontScale
    @State private var selectedChapter: UserGuideChapter = .quickStart
    
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "book.pages.fill")
                    .scaledFont(size: 18, weight: .bold, scale: fontScale)
                    .foregroundColor(.accentColor)
                Text("키움 국내주식 데이 트레이딩 자동매매 — 비즈니스 사용자 가이드")
                    .scaledFont(size: 16, weight: .bold, scale: fontScale)
                Spacer()
                Button("닫기") {
                    dismiss()
                }
                .scaledFont(size: 12, weight: .medium, scale: fontScale)
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(Color(nsColor: .controlBackgroundColor))
            
            Divider()
            
            HSplitView {
                VStack(alignment: .leading, spacing: 6) {
                    Text("목차 (7개 핵심 가이드)")
                        .scaledFont(size: 11, weight: .bold, scale: fontScale)
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.top, 12)
                    
                    ForEach(UserGuideChapter.allCases) { chapter in
                        let isSelected = selectedChapter == chapter
                        Button {
                            selectedChapter = chapter
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: chapter.iconName)
                                    .scaledFont(size: 12, scale: fontScale)
                                    .frame(width: 18)
                                Text(chapter.rawValue)
                                    .scaledFont(size: 12, weight: isSelected ? .bold : .medium, scale: fontScale)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(isSelected ? Color.accentColor : Color.clear)
                            )
                            .foregroundColor(isSelected ? .white : .primary)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(.horizontal, 10)
                .frame(minWidth: 240, maxWidth: 270)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
                
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        chapterContentView(for: selectedChapter)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minWidth: 580)
            }
        }
        .frame(width: 920, height: 660)
    }
    @ViewBuilder
    private func chapterContentView(for chapter: UserGuideChapter) -> some View {
        switch chapter {
        case .quickStart:
            guideHeader(
                title: "1. 서비스 개요 및 초기 설정 가이드",
                subtitle: "기관·외국인 수급 미시구조 분석과 엄격한 자금 통제를 결합한 초단타·데이 트레이딩 전용 플랫폼입니다."
            )
            guideCard(
                title: "① API 인증 및 투자 환경 연결 (상단 우측 [API 설정])",
                bullets: [
                    "모의투자(mockapi)와 실전투자(api)를 세그먼트 버튼으로 즉시 전환할 수 있으며, 각 환경에 발급된 App Key · App Secret · 계좌번호(8자리)를 입력합니다.",
                    "모든 인증 키는 macOS 시스템 Keychain에 암호화되어 안전하게 보관됩니다.",
                    "휴장일(주말·공휴일)에는 상단 [가상 시뮬] 버튼을 켜면 실제 장중 호가·체결 흐름을 모사한 환경에서 전 기능을 무제한 리허설할 수 있습니다."
                ]
            )
            guideCard(
                title: "② 실시간 시세 수신과 자동매매의 독립 제어",
                bullets: [
                    "시세수신 시작/종료: 앱 실행 시 자동으로 켜지며, 주문을 내지 않더라도 전 종목 현재가·캔들·이평선 각도·매매심리를 실시간 관제합니다.",
                    "자동매매 시작/종료: 실제 매수·매도 주문 집행 스위치입니다. 종료하더라도 보유 종목은 강제 매도되지 않으며 시세 관제는 계속 유지됩니다."
                ]
            )
            guideCard(
                title: "③ 전체 환경 백업 및 원클릭 복원 ([시스템 설정] > 백업 내보내기/불러오기)",
                bullets: [
                    "API 인증키, 감시 종목 바스켓, 거래소·수수료 설정, 튜닝한 전략 프리셋 전체를 하나의 JSON 파일로 백업하고 다른 Mac이나 재설치 환경에서 즉시 복원할 수 있습니다."
                ]
            )
            
        case .marketAndDB:
            guideHeader(
                title: "2. 거래소 구분 · 전 종목 로컬 DB · 감시 바스켓 운영",
                subtitle: "복수 거래소 환경 지원과 전 종목 메타데이터 기반의 우량 유동성 종목 선별 체계를 제공합니다."
            )
            guideCard(
                title: "① 대상 거래소 선택 (KRX · NXT · SOR)",
                bullets: [
                    "KRX (한국거래소): 한국거래소 단일 시장 기준으로 시세 조회, 잔고 평가 및 주문을 집행합니다. (모의투자 권장)",
                    "NXT (넥스트레이드): 대체거래소 전용 시장(_NX 시세 및 NXT 주문)으로 거래합니다.",
                    "SOR (최선집행): 잔고·시세는 KRX 기준을 사용하고, 실제 주문은 양 시장 중 유리한 호가로 자동 최선집행합니다."
                ]
            )
            guideCard(
                title: "② 당일 1회 전 종목 로컬 DB 및 시가총액 순위 산출",
                bullets: [
                    "매일 최초 실행 시 코스피·코스닥 상장 전 종목(약 4,300여 종)의 전일종가, 상장주식수, 관리/투자유의 상태, NXT 거래 가능 여부를 자동 동기화하여 로컬 DB에 저장합니다.",
                    "전일종가 × 상장주식수로 각 시장(KOSPI / KOSDAQ) 내 시가총액 및 시가총액 순위(1위~N위)를 자동 계산하여, 검색창에서 유동성이 검증된 대형 우량주를 즉시 선별할 수 있습니다."
                ]
            )
            guideCard(
                title: "③ 감시 종목 바스켓 및 종목별 매수 일시 중지(뮤트)",
                bullets: [
                    "바스켓에 추가한 종목은 앱을 종료해도 자동 저장되며, 각 종목 카드 우측 [매수 활성 / 매수 중지됨] 버튼으로 특정 종목의 신규 매수만 개별 차단할 수 있습니다."
                ]
            )
            
        case .strategyAlgorithms:
            guideHeader(
                title: "3. 핵심 매매 전략 알고리즘 및 진입·청산 원리",
                subtitle: "단순 가격 등락이 아닌 호가잔량 진정성과 추세 기울기를 결합해 승률과 손익비를 극대화합니다."
            )
            guideCard(
                title: "① 주가방어력 + 이평각도 전략 (정통 방어형)",
                bullets: [
                    "매수/매도 호가잔량비, 최근 15초 매수 체결강도, 최근 60초 하방 가격 방어율이 모두 기준치를 넘고, 5초 내 허수 매수호가 취소율이 한도 이하일 때만 진입합니다.",
                    "단순 이평선 돌파가 아니라 사용자가 체크한 이평선(3이평·5이평·20이평)의 실제 상승 각도(°)가 설정 각도 이상으로 가파르게 살아있을 때만 추세에 올라탑니다."
                ]
            )
            guideCard(
                title: "② VWAP 돌파 + 수급추종 전략 (기관 기준선 돌파형)",
                bullets: [
                    "장중 누적 거래량가중평균가격(VWAP)은 기관·외국인 알고리즘의 평균 매수 단가입니다.",
                    "주가가 VWAP를 상향 돌파한 직후 적정 이격 범위(예: +2.5% 이내)에서 강한 체결강도가 동반될 때 진입하며, 보유 중 VWAP를 -0.25% 이상 하향 이탈하면 추세 훼손으로 판단해 선제 청산합니다."
                ]
            )
            guideCard(
                title: "③ 세후 수익 기준 트레일링 스탑(Trailing Stop)",
                bullets: [
                    "매매 수수료와 증권거래세(기본 왕복 0.20%)를 공제한 순수 세후 수익률이 목표 익절률에 도달하면 트레일링 스탑이 발동하여, 고점 대비 설정 하락폭만큼 밀릴 때 수익을 확정 청산합니다."
                ]
            )
            
        case .sentimentAndDefense:
            guideHeader(
                title: "4. 시장참여자 매매심리 추정 & 공매도 매도벽 방어",
                subtitle: "호가·체결 미시구조에서 참여자의 심리와 기계적 매도 압력을 읽어 상투 물림과 급락을 방어합니다."
            )
            guideCard(
                title: "① 시장참여자 매매심리 지수 (0 ~ 100점)",
                bullets: [
                    "공격성(시장가 매수 체결 비중 35%) + 신뢰도(허수 취소를 차감한 순수 호가잔량비 30%) + 탄력성(하방 충격 흡수율 20%) + 긴급성(체결 가속도 15%)을 결합해 실시간 심리 온도를 산출합니다.",
                    "극단적 FOMO 과열 상투 추격 방지: 매매심리가 설정 상한(예: 88점) 이상으로 과열된 상투 구간에서는 추격 매수를 보류합니다.",
                    "패닉 투매 심리 급락 시 선제 청산: 보유 중 매매심리가 설정 하한(예: 20점) 이하로 급락하면 손절선 도달 전이라도 즉시 탈출합니다."
                ]
            )
            guideCard(
                title: "② 매도벽 급증 시 선제 청산 (공매도·프로그램 매도 방어)",
                bullets: [
                    "실시간 호가창에는 공매도 표기가 없지만, 기관·공매도 매물이 출회되면 매도잔량이 매수잔량의 2~3배 이상으로 급격히 불어납니다.",
                    "보유 중 총 매도잔량이 총 매수잔량 대비 설정 배수(예: 2.5배) 이상 급증하면 상단이 막힌 것으로 판단해 트레일링 스탑 전이라도 선제 청산합니다."
                ]
            )
            
        case .riskAndCapital:
            guideHeader(
                title: "5. 자금 통제 및 다중 비상 안전장치",
                subtitle: "자동매매에서 가장 중요한 계좌 생존과 원금 보호를 위한 하드웨어급 안전 가드입니다."
            )
            guideCard(
                title: "① 예수금 한도 보호 및 미수 매매 차단",
                bullets: [
                    "종목당 최대 투입금 한도 내에서만 1회 진입 수량을 계산하며, [미수 매매 차단] 스위치를 켜두면 보유 주문가능 현금(100%)을 초과하는 미수 레버리지 주문이 원천 차단됩니다."
                ]
            )
            guideCard(
                title: "② 일일 최대 손실 한도 자동 서킷브레이커",
                bullets: [
                    "당일 누적 세후 실현손실이 설정된 일일 최대 손실 한도(예: -300,000원)에 도달하면 잔여 보유 포지션을 전량 시장가 청산하고 자동매매를 즉시 영구 잠금(Kill Switch)합니다."
                ]
            )
            guideCard(
                title: "③ 장 마감 전 자동 일괄 청산 & 수동 비상 제어",
                bullets: [
                    "장 마감 전 설정 시각(기본 15:15)이 되면 오버나잇 갭하락 리스크를 없애기 위해 보유 종목을 전량 시장가 청산합니다.",
                    "상단 헤더의 [전량 청산]은 보유 주식을 즉시 현금화하며, 빨간색 [KILL SWITCH]는 모든 신규·진행 주문을 즉각 봉쇄합니다."
                ]
            )
            
        case .monitoringAndJournal:
            guideHeader(
                title: "6. 실시간 캔들 차트 · 시스템 로그 · 매매 일지 분석",
                subtitle: "데이터 기반의 복기와 전략 파라미터 튜닝을 위한 시각화 및 리포트 도구입니다."
            )
            guideCard(
                title: "① 멀티 타임프레임 캔들 차트 & VWAP 오버레이",
                bullets: [
                    "1분·3분·5분·20분봉 전환과 함께 MA3(초록)·MA5(주황)·MA20(보라) 이동평균선, 장중 누적 VWAP 기준선(하늘색), 하단 거래량 막대를 실시간으로 렌더링합니다.",
                    "실제 매수(▲)와 매도(▼) 체결 타점이 차트 캔들 위에 직접 표기되어 진입·청산 타이밍의 정확도를 직관적으로 검증할 수 있습니다."
                ]
            )
            guideCard(
                title: "② 세후 순손익 기반 매매 일지 및 CSV 내보내기",
                bullets: [
                    "모든 체결 내역은 왕복 거래비용을 차감한 실제 세후 순손익·승률·손익비(Profit Factor)로 자동 집계되며, 버튼 한 번으로 엑셀(CSV) 파일로 저장해 복기할 수 있습니다."
                ]
            )
            
        case .dailySOP:
            guideHeader(
                title: "7. 개장 전 ~ 장 마감 실전 표준 운영 절차 (SOP)",
                subtitle: "매일 아침 안정적인 자동매매 가동을 위한 권장 운영 루틴입니다."
            )
            guideCard(
                title: "① 08:45 ~ 08:55 (장 시작 전 준비)",
                bullets: [
                    "앱을 실행해 전 종목 로컬 DB 동기화 여부와 상단 [모의투자 / 실전투자] 및 [KRX / SOR] 배지를 확인합니다.",
                    "좌측 프리셋을 선택하고 [잔고 새로고침]을 눌러 당일 주문가능 예수금과 바스켓 종목의 직전 분봉 워밍업 상태를 확인합니다."
                ]
            )
            guideCard(
                title: "② 08:55 ~ 15:15 (정규장 가동)",
                bullets: [
                    "상단 [▶ 자동매매 시작] 버튼을 누릅니다. 09:00 정각 전까지는 '장 시작 전 대기' 상태로 안전하게 대기하다가 09:00 개장과 동시에 매매를 시작합니다.",
                    "15:15 자동 일괄 청산 후 [매매 일지] 탭에서 당일 승률과 순손익을 확인하고 CSV 매매 일지를 저장합니다."
                ]
            )
        }
    }
    
    private func guideHeader(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .scaledFont(size: 18, weight: .bold, scale: fontScale)
            Text(subtitle)
                .scaledFont(size: 12, scale: fontScale)
                .foregroundColor(.secondary)
            Divider()
                .padding(.top, 4)
        }
    }
    
    private func guideCard(title: String, bullets: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .scaledFont(size: 14, weight: .bold, scale: fontScale)
                .foregroundColor(.accentColor)
            
            ForEach(bullets, id: \.self) { bullet in
                HStack(alignment: .top, spacing: 8) {
                    Text("•")
                        .scaledFont(size: 12, weight: .bold, scale: fontScale)
                        .foregroundColor(.secondary)
                    Text(bullet)
                        .scaledFont(size: 12, scale: fontScale)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.2), lineWidth: 1))
    }
}
