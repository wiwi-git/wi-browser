# 구조

```
Claude / Codex
   │ MCP (stdio)
wi-mcp          얇은 브리지. AI 앱이 실행한다
   │ JSON 줄 단위, Unix 소켓 (0600)
WiBrowser.app
   ├ App            조립과 시작
   ├ UI             창, 탭 줄, 활동 패널, 연결 창
   ├ Agent          AI 세션, 권한과 승인, 도구
   │   └ Tools      도구 하나 = 파일 하나
   ├ Browser        탭, 저장, 다운로드, 인증서, 확장
   ├ Page           페이지 읽기, 네이티브 입력, 스크린샷
   └ Integrations   Claude, Codex의 연결 설정, Claude Code 실행
```

의존은 위에서 아래로만 흐른다. `Page`는 탭을, `Browser`는 AI를 모른다. 이유와 규칙은 [ADR 0004](adr/0004-layers-and-tools.md)에 있고 `ArchitectureTests`가 확인한다.

**모든 도구 호출은 `PolicyGate`를 지난다.** 입력 함수는 `InputPermit`을 요구하고, 그것은 `PolicyGate`만 만들 수 있다. 우회 경로를 만들지 않는다.

## 도구 호출의 흐름
`ControlServer`(연결) → `ToolRouter`(연결 승인, 일시정지, 기록) → 도구 파일 → `ToolCall`(탭 찾기, 권한, 결과 만들기) → `PolicyGate` → `InputDriver`

## 기능을 더할 곳
| 더할 것 | 고칠 곳 |
|---|---|
| AI 도구 | `WiProtocol/ToolCatalog`에 규격, `Agent/Tools/`에 파일, `ToolRegistry`에 한 줄. [MCP_TOOLS.md](MCP_TOOLS.md)도 고친다 |
| 웹페이지가 요청하는 새로운 일 | `TabRules`에 항목 하나. 사용자 탭과 AI 탭이 각각 답한다 |
| 방문 기록, 북마크 | `Browser`에 저장, `UI`에 화면. 다른 브라우저의 북마크는 `Browser/BookmarkImport`, 파이어폭스는 `Browser/FirefoxBookmarks`. 폴더는 북마크마다 적은 이름의 줄(`["여행", "일본"]`)이다 |
| 도구 막대의 버튼 | 늘 쓰는 것이 아니면 `UI/Toolbar`의 "더 보기" 메뉴에 넣는다. 막대에는 지금 할 일이 있을 때만 보이는 버튼(AI 멈춤, 작은 창, 나누기 끝내기, 다운로드)을 둔다 |
| 휠 버튼 스크롤 | `UI/AutoScroll` |
| 기본 브라우저 | `UI/DefaultBrowser`(확인, 바꾸기, 새 탭의 안내) |
| 탭 고정, 묶음, 차례, 찾기, 다시 열기 | `Browser/TabStore+Order`(차례와 찾기), `Browser/TabGroup`, `Browser/ClosedTabs`, `Browser/TabArchive`(저장), 화면은 `UI/TabBar`, `UI/TabItem`, `UI/TabFinder` |
| 앱에 하나뿐인 것(기록, 설정, 로그인, 확장, 탭의 저장) | `Browser/BrowserData`. 값은 `store.history`처럼 바로 읽고, 동작은 `store.data.save()`처럼 부른다 |
| 창마다 있는 것 | 탭과 선택은 `Browser/TabStore`, 창에 보이는 것은 `UI/BrowserWindow`. 메뉴와 버튼의 동작은 `BrowserWindow+Tabs`(탭), `+Page`(보고 있는 페이지), `+Windows`(떼어 내기, 이어받기)에 둔다 |
| 사용자의 마우스와 키를 먼저 보는 일 | `UI/WindowInput`. 탭 줄 위의 휠과 끌기는 `UI/TabDrag` |
| 창 여러 개 | AI의 탭은 늘 첫 창에 있다(`Agents.store`). 탭은 `TabStore.move(_:to:)`로 옮긴다 |
| 화면 나누기 | `Browser/TabStore`(무엇을 옆에 볼지), `Browser/PaneContainer`(너비와 막대), 누른 쪽 고르기는 `UI/WindowInput`, 새 탭과 오류 화면은 `UI/BrowserView` |
| 탭 넘기기 | `Agent/Agents`(넘기기, 되찾기, 닫기), `Agent/AITabRules`(`Loan`: 갈 수 있는 사이트), `Browser/TabStore`(웹뷰 바꾸기) |
| 영상 작은 창 | `Browser/FloatingVideo` |
| 확장 프로그램 | 실행은 WebKit이 맡고 관리는 `Browser/Extensions`. 광고 차단은 그 안의 `AdBlock`(직접 적은 목록), `FilterList`(목록 내려받기. 목록을 더하려면 `FilterSource`에 하나), `FilterRules`(규칙으로 바꾸기), `AdBlockUpdater`(갱신). [ADR 0005](adr/0005-web-extensions.md) |
| 새 탭 화면, 버튼 힌트 | `UI/NewTabPage`, `UI/Hints`. 창 안의 새 버튼에는 `hint(_:)`를, 따로 뜨는 창에서는 `help(_:)`를 단다 |
| 번역 | `Browser/Translator`(패널의 웹뷰와 주소), 고른 글은 `Page/UserMenuWebView`, 화면은 `UI/TranslatorPanel` |
| 소리로 읽기 | `Browser/ReadAloud`(순서와 상태), `Browser/Speech`(목소리), `Page/ArticleScript`(본문 뽑기와 칠하기), 화면은 `UI/ReadAloudBar` |
| 본문 크게 보기 | `Browser/Reader`(크기와 색), `Page/ReaderScript`(본문을 옮겨 페이지 위에 덮기), 화면은 `UI/ReaderBar`. 본문은 소리로 읽기와 같은 `ArticleScript.pickRoot`로 고른다. 링크를 뺀 긴 글이 모인 곳을 고르고, 같은 사이트의 프레임 안도 본다 |
| 주소창 해석 | `Browser/AddressInput`(주소, 북마크, 검색 순). 북마크의 키워드는 `Bookmarks.named(_:)`가 찾는다 |
| 사이트별 확대 | `Browser/SiteZoom` |
| 설정 | 값은 `Browser/Preferences`(`preferences.json`), 창은 `UI/SettingsView`. 새 갈래는 `SettingsPage`에 더한다. 읽기, 자막, 본문 보기의 설정은 그 기능이 저장한다 |
| 화면 설명 | `UI/ScreenDescriber`(허락, 물음, 상태), `Integrations/ClaudeCode`(실행과 답 읽기), `Page/Screenshot.forUser`(찍기), `Page/SecretScript`(가릴 곳), 화면은 `UI/DescriptionCard`. 다른 AI를 쓰려면 `PictureModel`을 하나 더 만든다 |
| 실시간 자막 | `Browser/LiveCaptions`(상태), `Browser/SoundTap`(브라우저의 소리 받기), `Browser/Captioner`(말과 소리를 글로), 화면은 `UI/CaptionBar`, 전체 화면 영상 위에서는 `UI/CaptionPanel`. [ADR 0006](adr/0006-live-captions.md) |
| 소리 나는 탭 표시 | `Page/PageSound`가 지켜보고 `Tab.isPlayingSound`에 담아 탭 줄에 보인다 |
| 하지 못한 이유 알리기 | `Browser/Notice`를 만들고 `UI/FloatingBar`의 `NoticeBar`로 보인다. 소리로만 알리지 않는다. 메뉴와 단축키의 것은 `BrowserWindow.notice`에 넣는다 |
| 움직임 | 새 움직임은 `accessibilityReduceMotion`이면 뺀다. 상태에 따라 그림이 바뀌는 버튼은 하나로 두고 그림만 바꾼다. 바꿔 끼우면 초점을 잃는다 |
| VoiceOver | 저절로 나타나는 것은 `UI/Announcer`로 알린다. 그림뿐인 버튼에는 `accessibilityLabel`을 단다. 여러 뷰를 하나로 묶으면 `accessibilityAction`은 묶은 뒤에 단다 |
| 보안 업데이트 알림 | `Browser/SecurityUpdates`(피드 받기와 버전 견주기), 화면은 `UI/RequestBars`의 `SecurityBar` |
| 다른 AI 앱 연결 | `Integrations` |

## 모듈 (Swift Package)

| 타깃 | 역할 | 의존성 |
|---|---|---|
| `WiBrowser` | 앱 실행 파일. UI, WebKit | `WiProtocol` |
| `WiProtocol` | 소켓 메시지 타입, 도구 규격(이름, 설명, 인자) | 없음 |
| `wi-mcp` | MCP 서버. 요청을 소켓으로 전달 | `WiProtocol`, MCP Swift SDK |

자동 검증은 SwiftPM과 번들 스크립트로, Xcode 실행과 Archive는 `WiBrowser.xcodeproj`로 한다. 둘은 같은 소스 폴더를 쓴다. MCP SDK는 브리지에만 링크해 앱을 규격 변화에서 떼어 놓는다.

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
3. AI 커서와 마우스를 옮기고, 자리와 요소를 다시 확인한다(`ToolCall.aim`). 허가받은 것과 달라져 위험하면 권한 검사부터 다시 한다.
4. `NSEvent`를 만들어 웹뷰에 직접 전달한다.
5. 한글은 `NSTextInputClient.insertText`로 넣는다. 키 이벤트로 자모를 치지 않는다. Google 문서처럼 조합 이벤트를 기다리는 편집기에서는 아직 확인하지 않았다.

페이지가 쓰지 않은 키는 WebKit이 앱으로 돌려보낸다. 주소창 등에 들어가지 않도록 보낸 시각으로 알아보고 버린다.

페이지가 `draggable` 요소로 끌기를 시작하면 WebKit은 맥의 끌기로 넘긴다. AI 탭의 웹뷰(`PageView`)는 AppKit의 옛 함수 `dragImage:at:…`를 재정의해 이를 받아 두고, 놓는 일을 웹뷰에 직접 알린다. 이 함수가 없어지면 끌기는 `input_failed`로 거절한다. AI의 오른쪽 클릭이 띄우는 맥의 메뉴는 비운다. 뜨면 앱이 멈추기 때문이다.

시스템 포인터를 쓰지 않으므로 손쉬운 사용 권한이 필요 없다.

## AI 커서
웹페이지 DOM이 아니라 **웹뷰 위의 투명한 AppKit 뷰**에 그린다. 페이지가 감지하거나 건드릴 수 없고, 이벤트는 통과시킨다. AI마다 색과 이름을 붙인다. 사용자가 그 탭을 보고 있을 때만 움직임이 끝나기를 기다린다.

승인 막대도 웹페이지 위에 겹쳐 그린다. 페이지 크기가 바뀌면 AI가 찾은 좌표가 어긋나기 때문이다.

## 탭과 세션
- MCP 연결 하나가 세션 하나다. 세션이 연 탭은 그 AI의 그룹에 들어간다.
- 같은 탭의 조작은 순서대로, 다른 탭은 동시에 실행한다.
- AI가 연 탭은 사용자의 현재 탭을 바꾸지 않는다.

## 프로필

| 프로필 | 쓰는 탭 | 읽기 스크립트 |
|---|---|---|
| 개인 | 사용자가 여는 탭 | 넣지 않음. AI 도구가 읽을 방법이 없다 |
| AI | AI가 여는 탭, 사용자가 ⇧⌘N로 여는 탭 | 넣음 |
| 개인(넘긴 탭) | 사용자가 AI에게 넘긴 탭과 그 탭이 띄운 창 | 넣음. 되찾으면 스크립트 없는 웹뷰로 바꾼다 |

확장은 이 셋을 서로 다른 자리(`ExtensionSpace`)로 본다. 사용자가 추가한 확장은 첫 번째에서만, 광고 차단은 셋 모두에서 돈다.

AI가 로그인된 사이트를 쓰게 하려면 사용자가 ⇧⌘N로 연 탭에서 직접 로그인한다. 쿠키는 공유되지만 그 탭 자체는 AI에게 보이지 않는다.

사용자의 탭(AI에게 넘긴 탭 포함, 그 탭이 띄운 창 제외)과 묶음만 `tabs.json`에 저장하고 재실행 때 복원한다. 복원한 탭은 고를 때 불러온다. 방문 기록(`history.json`)과 북마크(`bookmarks.json`)도 사용자의 탭만 다룬다. 이 파일들과 `permissions.json`은 `PrivateFile`로 읽고 쓴다. 확장은 `extensions/`에 하나씩 복사해 두고 켜짐과 확인받은 권한은 `extensions.json`에, 받은 광고 목록은 `extensions-*.txt`에, 끈 목록은 `extensions-lists-off.json`에 둔다. 보안 업데이트를 마지막으로 확인한 결과는 `security-updates.json`에, 소리로 읽는 빠르기는 `read-aloud.json`에, 크게 보기의 크기와 색은 `reader.json`에, 화면 설명을 허락했는지는 `screen-describer.json`에, 자막의 말과 크기는 `captions.json`에, 사이트별 확대는 `site-zoom.json`에 둔다. AI 작업 기록은 `activity/`에 하루 한 파일씩 덧붙인다.

## 테스트용 실행
`WI_BROWSER_TEST_DIR`을 주면 소켓, 탭, 권한, 방문 기록, 북마크, AI 작업 기록, 다운로드, 확장을 그 폴더에 두고 쿠키는 메모리에만 둔다. 광고 목록은 자동으로 받지 않는다(Xcode에서 실행할 때도 그렇다). 재실행을 시험할 때만 `WI_BROWSER_TEST_STORE`에 UUID를 줘 별도 저장소를 쓴다.

## 주의할 제약
- **소켓 경로는 104바이트보다 짧아야 한다.** `~/Library/Application Support/WiBrowser/control.sock`을 쓰고 시작할 때 길이를 검사한다.
- WKWebView에는 CDP가 없다. 네트워크 가로채기와 응답 본문은 범위에서 뺀다.
- 숨은 웹뷰는 멈출 수 있다. 그래서 AI 탭을 숨기지 않고 **현재 탭 뒤에 겹쳐 두고**, `inactiveSchedulingPolicy = .none`을 쓴다. 뒤 탭에 사용자의 마우스 움직임이 전달되는지는 확인하지 않았다.
- 창이 다른 창에 완전히 가려지면 WebKit이 화면을 그리지 않는다. 입력과 읽기는 되지만 창 캡처는 비어 보인다.
- 막힌 포트(예: 9번)로 가면 WebKit이 오류 없이 빈 페이지를 보여준다.
- 영상 작은 창을 켜는 설정과 프레임 목록(`_frames:`)은 WebKit의 비공개 이름이다. 없으면 켜지 않거나 맨 위 프레임에서만 찾는다. 창이 뜨거나 닫힌 뒤 1초 안의 요청은 맥이 버리므로 기다렸다가 보낸다.
- 웹뷰의 설정은 만든 뒤에 바꿀 수 없다. 탭의 주인이 바뀌면 새 웹뷰를 만들고 `interactionState`를 옮긴다. 이때 WebKit이 양식을 다시 보내려 하므로 `TabEvents`가 막는다.
- 앱을 끄면 소켓과 하위 프로세스가 모두 사라져야 한다.
