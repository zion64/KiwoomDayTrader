# Kiwoom realtime WebSocket API spec

`kiwoom_realtime_api_spec.json` contains the 19 realtime TRs documented on
pages 875–930 of the supplied Kiwoom REST API PDF. Its `apis`, `meta`,
`request`, `response`, and example fields follow the structure of the
[official Kiwoom API spec](https://github.com/Kiwoom-Securities/Kiwoom-REST-API/blob/main/kiwoom/_data/kiwoom_api_spec.json).

The supplied PDF specifies `/api/websocket`; the current official GitHub spec
lists `/api/dostk/websocket`. This JSON follows the supplied PDF, so verify the
WebSocket path against the Kiwoom documentation in use before connecting.

The request and response schemas describe per-TR `REG`/`REMOVE` and `REAL`
messages. Connection-level `LOGIN` and `PING` messages are not included.
