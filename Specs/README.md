# 키움 실시간 WebSocket API 명세

`kiwoom_realtime_api_spec.json`에는 제공된 키움 REST API PDF 875–930쪽에
수록된 실시간 TR 19개가 들어 있습니다. `apis`, `meta`, `request`,
`response` 및 예제 필드는 [키움 공식 API 명세](https://github.com/Kiwoom-Securities/Kiwoom-REST-API/blob/main/kiwoom/_data/kiwoom_api_spec.json)의 구조를 따릅니다.

앱은 환경설정에 등록된 `실시간시세` 엔드포인트에서 WebSocket 경로를 가져옵니다.
Bruno에서 현재 설정된 경로가 `/api/websocket`임을 확인했으며, 제공된 PDF의
경로와 일치합니다. 현재 공식 GitHub 명세에는 `/api/dostk/websocket`으로
기재되어 있어 출처 간 차이를 이 문서에 기록합니다. 엔드포인트는 환경설정에서
변경할 수 있으므로 어느 경로도 코드에 고정된 값으로 간주하지 않습니다.

요청·응답 스키마는 TR별 `REG`/`REMOVE` 등록·해지 메시지와 `REAL` 실시간
메시지를 설명합니다. 연결 단계의 `LOGIN` 및 `PING` 메시지는 포함하지 않습니다.

실시간 FID 진단 설명은 공식 원본 `kiwoom_api_spec.json`의 정확한
`meta["API ID"]`와 `response.body`의 `values` 필드에서 조회합니다. 앱은 기존
공식 명세 모니터의 다운로드 결과를 재사용하고 설명 메타데이터만 캐시하며,
JSON 파일 자체를 앱 번들에 포함하거나 원시 WebSocket 값을 로그에 기록하지 않습니다.
