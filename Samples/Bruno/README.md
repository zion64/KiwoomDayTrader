# Kiwoom WebSocket samples for Bruno

This collection contains separate real-time subscription requests for stock
trades (`0B`) and order-book depth (`0D`). Both use the Kiwoom WebSocket
endpoint and the same login-then-register flow as the app.

## Setup

1. Open `Samples/Bruno` as a collection in Bruno.
2. Select the `Mock` environment for paper trading, or `Production` for a
   production account.
3. Set that environment's secret `accessToken` to a valid Kiwoom access token.
   The token is declared as a secret and is not stored in these collection files.
4. Open either request and connect.
5. Send the `LOGIN` message first. Wait for a `LOGIN` response with
   `return_code: 0`, then send that request's `Subscribe` message.
6. Use `005930` as the sample symbol, or replace it with a symbol you want to
   monitor.

The registration payload uses `grp_no: "1"` and `refresh: "0"` to match the
app's initial subscription. The requests are receive-only market-data
subscriptions; they do not place orders.

If the server sends a JSON message with `trnm: "PING"`, select the
`Echo server PING manually` message, replace its body with the exact JSON text
received from the server, and send it on the open connection. The included
`{"trnm":"PING"}` body is only a simple example; preserve any additional fields
from the received message. This is an application-level echo, not a `PONG`
message. Bruno's saved message cannot automatically copy changing server
payloads, so this step is manual.
