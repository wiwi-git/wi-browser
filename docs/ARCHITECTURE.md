# 구조

```
Claude / Codex
   │ MCP (stdio)
wi-mcp          얇은 브리지. AI 앱이 실행한다
   │ JSON 줄 단위, Unix 소켓 (0600)
WiBrowser.app
   ├ ControlServer   연결 수락, AI별 세션
   ├ PolicyGate      권한 검사, 승인, 일시정지
   ├ ToolRouter      도구 실행, 탭별 순서 보장
   ├ PageReader      스냅샷, 본문, 스크린샷
   ├ InputDriver     네이티브 마우스, 키보드 이벤트
   ├ ActivityLog     동작 기록 → 활동 패널 (3단계)
   └ TabStore        WKWebView 탭, 프로필
```

**모든 도구 호출은 `PolicyGate`를 지난다.** 우회 경로를 만들지 않는다.

## 모듈 (Swift Package)

| 타깃 | 역할 | 의존성 |
|---|---|---|
| `WiBrowser` | 앱 실행 파일. UI, WebKit | `WiProtocol` |
| `WiProtocol` | 소켓 메시지 타입, 도구 이름과 인자 | 없음 |
| `wi-mcp` | MCP 서버. 요청을 소켓으로 전달 | `WiProtocol`, MCP Swift SDK |

Xcode 프로젝트 없이 SwiftPM과 번들 스크립트로 `.app`을 만든다. MCP SDK는 브리지에만 링크해 앱을 규격 변화에서 떼어 놓는다.

## 읽기: 스냅샷
1. 격리된 `WKContentWorld`의 스크립트가 모든 프레임에서 돈다.
2. 프레임마다 보이는 요소의 역할, 이름, 상태를 모은다.
3. 앱이 프레임 결과를 합치고 `e12`, 프레임 안은 `f1e2` 같은 ref를 붙인다.
4. ref는 탭과 문서에 묶인다. 페이지가 바뀌면 `stale_ref`로 거절한다.

프레임의 위치는 `window.parent[i]` 비교로 찾는다. 다른 도메인에서도 되고, 메시지를 주고받지 않아 페이지가 속일 수 없다. shadow root 안의 iframe은 이 방법으로 찾지 못한다.

closed shadow DOM은 월드 설정으로 읽는다([ADR 0003](adr/0003-closed-shadow-dom.md)).

## 조작: 입력
1. ref의 요소를 화면 안으로 스크롤하고 프레임 위치를 더해 좌표를 구한다.
2. 그 좌표의 최상위 요소가 대상인지 확인한다. 가려졌으면 `covered`와 가린 요소를 돌려준다.
3. AI 커서를 옮긴 뒤 `NSEvent`를 만들어 웹뷰에 직접 전달한다.
4. 한글은 `NSTextInputClient.insertText`로 넣는다. 키 이벤트로 자모를 치지 않는다. Google 문서처럼 조합 이벤트를 기다리는 편집기에서는 아직 확인하지 않았다.

시스템 포인터를 쓰지 않으므로 손쉬운 사용 권한이 필요 없다.

## AI 커서
웹페이지 DOM이 아니라 **웹뷰 위의 투명한 AppKit 뷰**에 그린다. 페이지가 감지하거나 건드릴 수 없고, 이벤트는 통과시킨다. AI마다 색과 이름을 붙인다.

## 탭과 세션
- MCP 연결 하나가 세션 하나다. 세션이 연 탭은 그 AI의 그룹에 들어간다.
- 같은 탭의 조작은 순서대로, 다른 탭은 동시에 실행한다.
- AI가 연 탭은 사용자의 현재 탭을 바꾸지 않는다.

## 주의할 제약
- **소켓 경로는 104바이트보다 짧아야 한다.** `~/Library/Application Support/WiBrowser/control.sock`을 쓰고 시작할 때 길이를 검사한다.
- WKWebView에는 CDP가 없다. 네트워크 가로채기와 응답 본문은 범위에서 뺀다.
- 숨은 웹뷰는 멈출 수 있다. 그래서 AI 탭을 숨기지 않고 **현재 탭 뒤에 겹쳐 두고**, `inactiveSchedulingPolicy = .none`을 쓴다. 뒤 탭에 사용자의 마우스 움직임이 전달되는지는 확인하지 않았다.
- 앱을 끄면 소켓과 하위 프로세스가 모두 사라져야 한다.
