# 키움 실시간 WebSocket API 명세

`kiwoom_realtime_api_spec.json`에는 제공된 키움 REST API PDF 875–930쪽에
수록된 실시간 TR 19개가 들어 있습니다. `apis`, `meta`, `request`,
`response` 및 예제 필드는 [키움 공식 API 명세](https://github.com/Kiwoom-Securities/Kiwoom-REST-API/blob/main/kiwoom/_data/kiwoom_api_spec.json)의 구조를 따릅니다.
공식 JSON에도 이 19개 실시간 TR이 포함되어 있으며, 사용자는 공식 JSON을
앱의 REST·WebSocket 명세 대조 기준으로 선택했습니다. PDF 기반
`kiwoom_realtime_api_spec.json`은 별도의 참고 자료입니다.

앱은 환경설정에 등록된 `실시간시세` 엔드포인트에서 WebSocket 경로를 가져옵니다.
Bruno에서 현재 설정된 경로가 `/api/websocket`임을 확인했으며, 제공된 PDF의
경로와 일치합니다. 현재 공식 GitHub 명세에는 `/api/dostk/websocket`으로
기재되어 있어 출처 간 차이를 이 문서에 기록합니다. 엔드포인트는 환경설정에서
변경할 수 있으므로 어느 경로도 코드에 고정된 값으로 간주하지 않습니다.

요청·응답 스키마는 TR별 `REG`/`REMOVE` 등록·해지 메시지와 `REAL` 실시간
메시지를 설명합니다. 연결 단계의 `LOGIN` 및 `PING` 메시지는 포함하지 않습니다.
