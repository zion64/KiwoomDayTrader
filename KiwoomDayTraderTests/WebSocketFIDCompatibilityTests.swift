// [WebSocketFIDCompatibilityTests.swift - 블럭 1/1]
// ============================================================================
// 파일명: WebSocketFIDCompatibilityTests.swift
// 설명: 합성 REAL 응답의 TR/FID 매핑과 동적 JSON 경계 검증
// 변경이력:
// 1. 2027-01-02 19:14, Copilot, 키움 실시간 명세 및 미확인 FID 보존 회귀 테스트 추가
// ============================================================================

import XCTest
@testable import KiwoomDayTrader

actor UnusedWebSocketAuth: AuthManagingProtocol {
    func getValidToken() async throws -> String { throw URLError(.cancelled) }
    func invalidateAndRefreshToken() async throws -> String { throw URLError(.cancelled) }
}

final class WebSocketFIDCompatibilityTests: XCTestCase {
    /// 2027-01-02 19:14, Copilot, 주식체결과 주식호가잔량의 공식 FID 및 숫자 경계를 검증합니다.
    func testTradeAndOrderBookFIDMappings() async throws {
        let client = KiwoomWebSocketClient(isMockTrading: true, authManager: UnusedWebSocketAuth())
        let ticks = await client.connectAndStream()
        let response = try WebSocketRealtimeResponse(body: """
        {"trnm":"REAL","data":[
          {"type":"0B","item":"TEST","values":{"10":"-1,200","15":-7,"16":"+1100","17":1300,"18":"-1000","9999":{"future":true}}},
          {"type":"0D","item":"TEST","values":{"41":"+1210","50":"1300","51":1190,"60":"1100","61":3,"70":"4","71":"5","80":6,"121":"700","125":800}}
        ]}
        """)
        await client.handleRealtimeResponse(response)
        for price in ["null", "\"\"", "\" \"", "0", "1e100", "-9223372036854775808"] {
            let invalid = try WebSocketRealtimeResponse(body: """
            {"trnm":"REAL","data":[{"type":"0B","item":"OTHER","values":{"10":\(price)}}]}
            """)
            await client.handleRealtimeResponse(invalid)
        }
        let missing = try WebSocketRealtimeResponse(body: """
        {"trnm":"REAL","data":[{"type":"0B","item":"OTHER","values":{}},{"type":"0D","item":"OTHER","values":{}}]}
        """)
        await client.handleRealtimeResponse(missing)
        await client.disconnect()

        var iterator = ticks.makeAsyncIterator()
        let tradeResult = await iterator.next()
        let trade = try XCTUnwrap(tradeResult)
        XCTAssertEqual(trade.currentPrice, 1200)
        XCTAssertEqual(trade.volume, 7)
        XCTAssertFalse(trade.isBuyExecution)
        XCTAssertEqual(trade.intradayOpenPrice, 1100)
        XCTAssertEqual(trade.intradayHighPrice, 1300)
        XCTAssertEqual(trade.intradayLowPrice, 1000)

        let bookResult = await iterator.next()
        let book = try XCTUnwrap(bookResult)
        XCTAssertEqual(book.currentPrice, 1200)
        XCTAssertEqual(book.bestAskPrice, 1210)
        XCTAssertEqual(book.bestBidPrice, 1190)
        XCTAssertEqual(book.totalAskVolume, 700)
        XCTAssertEqual(book.totalBidVolume, 800)
        XCTAssertEqual(book.askLevels, [OrderBookLevel(price: 1300, volume: 4), OrderBookLevel(price: 1210, volume: 3)])
        XCTAssertEqual(book.bidLevels, [OrderBookLevel(price: 1190, volume: 5), OrderBookLevel(price: 1100, volume: 6)])

        let end = await iterator.next()
        XCTAssertNil(end)
    }

    /// 2027-01-02 19:14, Copilot, 다양한 TR 분기와 알려진 FID 추출 및 전체 원문 보존을 검증합니다.
    func testRealtimeDispatchAndUnknownValues() async throws {
        let body = """
        {"trnm":"REAL","future_top":{"enabled":true},"data":[
          {"type":"00","item":"","values":{"9001":"TEST","302":" 가상종목 ","9203":123,"907":2,"910":"-1200","911":3,"unknown":[null,true,{"x":1}]}},
          {"type":"04","item":"TEST","values":{"930":4,"931":"1,100","951":"999999"}},
          {"type":"0g","item":"TEST_NX","values":{"307":"-1000","305":1300,"306":"-700","382":40,"370":" 주의 "}},
          {"type":"0J","item":"001","values":{"10":"2500.5","11":10,"12":"0.40","25":5}},
          {"type":"0s","item":"","values":{"215":3,"20":"090000","214":"000000"}},
          {"type":"0G","item":"TEST","values":{"307":"1"}}
        ]}
        """
        let response = try WebSocketRealtimeResponse(body: body)
        let client = KiwoomWebSocketClient(isMockTrading: true, authManager: UnusedWebSocketAuth())
        let notices = await client.executionNoticeStream()
        let references = await client.symbolReferenceInfoStream()
        let sectors = await client.sectorIndexStream()
        let sessions = await client.marketSessionNoticeStream()
        await client.handleRealtimeResponse(response)
        await client.disconnect()

        var noticeIterator = notices.makeAsyncIterator()
        let executionValue = await noticeIterator.next()
        let execution = try XCTUnwrap(executionValue)
        XCTAssertEqual(execution.noticeType, "00")
        XCTAssertEqual(execution.symbol, "TEST")
        XCTAssertEqual(execution.stockName, "가상종목")
        XCTAssertEqual(execution.orderNumber, "123")
        XCTAssertEqual(execution.side, .buy)
        XCTAssertEqual(execution.filledPrice, 1200)
        XCTAssertEqual(execution.filledQuantity, 3)
        XCTAssertNil(execution.holdingQuantity)
        XCTAssertEqual(execution.realtimeResponse?.rawBody, body)
        XCTAssertEqual(execution.realtimeResponse?.data.count, 6)
        XCTAssertEqual(execution.realtimeResponse?.data[0].values?["unknown"], .array([.null, .boolean(true), .object(["x": .integer(1)])]))
        let balanceValue = await noticeIterator.next()
        let balance = try XCTUnwrap(balanceValue)
        XCTAssertEqual(balance.noticeType, "04")
        XCTAssertEqual(balance.holdingQuantity, 4)
        XCTAssertEqual(balance.averageBuyPrice, 1100)
        XCTAssertEqual(balance.realtimeResponse?.data[1].values?["951"], .string("999999"))
        let endNotice = await noticeIterator.next()
        XCTAssertNil(endNotice)

        var referenceIterator = references.makeAsyncIterator()
        let referenceValue = await referenceIterator.next()
        let reference = try XCTUnwrap(referenceValue)
        XCTAssertEqual(reference.symbol, "TEST")
        XCTAssertEqual(reference.basePrice, 1000)
        XCTAssertEqual(reference.upperLimitPrice, 1300)
        XCTAssertEqual(reference.lowerLimitPrice, 700)
        XCTAssertEqual(reference.marginRateText, "40")
        XCTAssertEqual(reference.stockStatusNote, "주의")
        let endReference = await referenceIterator.next()
        XCTAssertNil(endReference)

        var sectorIterator = sectors.makeAsyncIterator()
        let sectorValue = await sectorIterator.next()
        let sector = try XCTUnwrap(sectorValue)
        XCTAssertEqual(sector.price, 2500.5)
        XCTAssertEqual(sector.change, -10)
        XCTAssertEqual(sector.changePercent, -0.4)
        var sessionIterator = sessions.makeAsyncIterator()
        let sessionValue = await sessionIterator.next()
        let session = try XCTUnwrap(sessionValue)
        XCTAssertEqual(session.operationCode, "3")
        XCTAssertEqual(session.eventTimeHHMMSS, "090000")
        XCTAssertEqual(session.remainingTimeHHMMSS, "000000")
    }

    /// 2027-01-02 19:14, Copilot, 필수 FID 누락과 빈 값은 해당 항목만 건너뛰는지 검증합니다.
    func testMissingAndEmptyValuesDoNotBlockOtherEntries() async throws {
        let body = """
        {"trnm":"REAL","data":[
          {"type":"0s","values":{"215":""}},
          {"type":"0s","values":null},
          {"type":"0g","item":"TEST","values":{"307":"","382":"","370":""}},
          {"type":"0J","item":"001","values":{"10":""}},
          {"type":"04","item":"","values":{"951":"999"}},
          {"type":"0s","values":{"215":" b ","20":null}},
          {"type":"04","item":"TEST","values":{"930":"","931":null,"951":"999","unknown":42}}
        ]}
        """
        let response = try WebSocketRealtimeResponse(body: body)
        let client = KiwoomWebSocketClient(isMockTrading: true, authManager: UnusedWebSocketAuth())
        let notices = await client.executionNoticeStream()
        let sessions = await client.marketSessionNoticeStream()
        let references = await client.symbolReferenceInfoStream()
        let sectors = await client.sectorIndexStream()
        await client.handleRealtimeResponse(response)
        await client.disconnect()
        var noticeIterator = notices.makeAsyncIterator()
        let noticeValue = await noticeIterator.next()
        let notice = try XCTUnwrap(noticeValue)
        XCTAssertEqual(notice.symbol, "TEST")
        XCTAssertEqual(notice.holdingQuantity, 0)
        XCTAssertEqual(notice.averageBuyPrice, 0)
        XCTAssertEqual(notice.realtimeResponse?.rawBody, body)
        let endNotice = await noticeIterator.next()
        XCTAssertNil(endNotice)
        var sessionIterator = sessions.makeAsyncIterator()
        let sessionValue = await sessionIterator.next()
        let session = try XCTUnwrap(sessionValue)
        XCTAssertEqual(session.operationCode, "b")
        XCTAssertEqual(session.eventTimeHHMMSS, "")
        let endSession = await sessionIterator.next()
        XCTAssertNil(endSession)
        var referenceIterator = references.makeAsyncIterator()
        let endReference = await referenceIterator.next()
        XCTAssertNil(endReference)
        var sectorIterator = sectors.makeAsyncIterator()
        let endSector = await sectorIterator.next()
        XCTAssertNil(endSector)
    }
}
