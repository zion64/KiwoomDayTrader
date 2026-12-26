// ============================================================================
// 파일명: OrderResult.swift
// 생성일시: 2026-12-25 13:30:00
// 설명: 증권사 주문 API 실행 후 반환되는 주문번호, 성공 여부, 응답 메시지를 표현하는 모델 모듈
// ============================================================================

import Foundation

/// 주식 매매 주문 실행 결과 도메인 모델
struct OrderResult: Sendable {
    let isSuccess: Bool
    let orderNumber: String?
    let symbol: String
    let side: OrderRequest.Side
    let executedQuantity: Int
    let executedPrice: Int
    let message: String
}

