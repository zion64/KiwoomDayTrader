// 주식 호가잔량 실시간구독 예제

import com.google.gson.Gson;
import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import org.java_websocket.client.WebSocketClient;
import org.java_websocket.handshake.ServerHandshake;

import java.net.URI;
import java.net.URISyntaxException;
/*
// 해당 예제를 사용하시려면 아래와 같이 추가하시길 바랍니다.

// 1. MAVEN -> pom.xml
<dependency>
	<groupId>org.java-websocket</groupId>
	<artifactId>Java-WebSocket</artifactId>
	<version>1.5.7</version>
</dependency>
<dependency>
	<groupId>com.google.code.gson</groupId>
	<artifactId>gson</artifactId>
	<version>2.11.0</version>
</dependency>
<dependency>
	<groupId>org.slf4j</groupId>
	<artifactId>slf4j-api</artifactId>
	<version>2.0.16</version>
</dependency>

// 2. Gradle -> build.gradle
// implementation 'org.java-websocket:Java-WebSocket:1.5.3'
// implementation 'com.google.code.gson:gson:2.10'
// implementation 'org.slf4j:slf4j-simple:2.0.7'
*/

public class MyWebSocketClient extends WebSocketClient {
	private static final String SOCKET_URL = "wss://mockapi.kiwoom.com:10000/api/websocket"; // 모의투자 접속 URL
	// private static final String SOCKET_URL = "wss://api.kiwoom.com:10000/api/websocket"; // 접속 URL
	private static final String ACCESS_TOKEN = "사용자AccessToken"; // 발급 받은 accessToken 입력
	private static final Gson gson = new Gson();

	public MyWebSocketClient(URI serverUri) {
		super(serverUri);
	}

	@Override
	public void onOpen(ServerHandshake handshake) {
		System.out.println("서버와 연결되었습니다.");

		// 로그인 메시지 전송
		JsonObject loginMessage = new JsonObject();
		loginMessage.addProperty("trnm", "LOGIN");
		loginMessage.addProperty("token", ACCESS_TOKEN);
		sendMessage(loginMessage);
	}

	@Override
	public void onMessage(String message) {
		try {
			JsonObject response = gson.fromJson(message, JsonObject.class);
			String trnm = response.has("trnm") ? response.get("trnm").getAsString() : "";

			if ("LOGIN".equals(trnm)) {
				if (!"0".equals(response.get("return_code").getAsString())) {
					System.out.println("로그인 실패: " + response.get("return_msg").getAsString());
					close();
				} else {
					System.out.println("로그인 성공");
				}
			} else if ("PING".equals(trnm)) {
				sendMessage(response); // 그대로 응답
			}

			if (!"PING".equals(trnm)) {
				System.out.println("실시간 시세 서버 응답: " + response.toString());
			}
		} catch (Exception e) {
			e.printStackTrace();
		}
	}

	@Override
	public void onClose(int code, String reason, boolean remote) {
		System.out.println("연결 종료: " + reason);
	}

	@Override
	public void onError(Exception ex) {
		System.out.println("WebSocket 오류 발생: " + ex.getMessage());
	}

	private void sendMessage(JsonObject message) {
		if (this.isOpen()) {
			try {
				String jsonMessage = gson.toJson(message);
				this.send(jsonMessage);
				System.out.println("Message sent: " + jsonMessage);
			} catch (Exception e) {
				e.printStackTrace();
			}
		}
	}

	 public static void main(String[] args) {
		try {
			MyWebSocketClient client = new MyWebSocketClient(new URI(SOCKET_URL));
			client.connectBlocking(); // 동기적으로 연결 대기
			// 메시지 생성
			JsonObject registerMessage = new JsonObject();
			registerMessage.addProperty("trnm", "REG"); // 서비스명
			registerMessage.addProperty("grp_no", "1"); // 그룹번호
			registerMessage.addProperty("refresh", "1"); // 기존등록유지여부
			registerMessage.addProperty("data", ""); // 실시간 등록 리스트

			// "item" 값을 배열로 설정
			JsonArray itemArray = new JsonArray();
			itemArray.add("005930"); // 실시간 등록 요소

			// "type" 값을 배열로 설정
			JsonArray typeArray = new JsonArray();
			typeArray.add("0D"); // 실시간 항목

			// 실시간 항목, 종목 jsonObject 등록 
			JsonObject dataObject = new JsonObject();
			dataObject.add("item", itemArray);
			dataObject.add("type", typeArray);

			// 실시간 항목, 종목 json 형식으로 메시지 저장 
			registerMessage.add("data", gson.toJsonTree(new JsonObject[]{dataObject}));

			// 1초 대기 
			Thread.sleep(1000);

			// 실시간 메시지 전송
			client.sendMessage(registerMessage);
		} catch (URISyntaxException | InterruptedException e) {
			e.printStackTrace();
		}
	}
}