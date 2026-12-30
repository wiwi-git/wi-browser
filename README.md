# wi browser

AI와 사용자가 같은 화면을 보며 함께 쓰는 맥 네이티브 웹브라우저.

- AI(Claude, Codex 등)는 MCP로 페이지를 읽고 조작한다.
- 사용자는 AI가 무엇을 하는지 실시간으로 보고, 언제든 멈추거나 직접 조작한다.

**현재 상태:** 탭, 주소창, 찾기, 다운로드, 방문 기록(⌘Y), 북마크(⌘D), 확장 프로그램과 광고 차단이 되는 브라우저에 AI 도구 20개, 사이트별 권한과 승인, 30일치 AI 작업 기록, AI 앱 연결 버튼이 있다. 남은 일은 [로드맵](docs/ROADMAP.md)에 있다.

개인 탭과 AI 탭은 로그인 상태를 나눠 쓴다. AI는 사용자의 탭을 볼 수 없다. 위험한 동작을 모두 알아보지는 못하므로, 은행과 결제 사이트는 "사이트 권한"에서 차단해 둔다.

## 설치와 업데이트

[릴리스](https://github.com/wiwi-git/wi-browser/releases)에서 압축 파일을 받아 풀고, `WiBrowser.app`을 응용 프로그램 폴더로 옮긴다. macOS 26 이상, 애플 실리콘 맥에서 돌아간다. 앱이 스스로 업데이트하지는 않는다. 패스키 로그인은 Apple의 허가가 필요해 아직 안 된다.

소스에서 직접 만들어 넣으려면:

```bash
scripts/release.sh --install
```

응용 프로그램 폴더에 넣는다. 업데이트할 때도 앱을 종료한 뒤 같은 명령을 쓴다. 이전 앱은 `build/previous`에 하나 남는다.

## 설정

**wi browser → 설정…**(⌘,)을 열면 왼쪽에 갈래가, 오른쪽에 내용이 나온다.

| 갈래 | 바꿀 수 있는 것 |
|---|---|
| 일반 | 기본 브라우저, 켤 때 지난 탭이나 새 탭 |
| 화면 | 밝게·어둡게, 기본 확대 배율 |
| 검색 | 검색 엔진(Google, 네이버, 다음, Bing, DuckDuckGo), 주소창의 제안 |
| 다운로드 | 받은 파일을 둘 폴더 |
| 읽기와 자막 | 읽는 빠르기, 본문 크게 보기의 글자와 색, 자막의 말과 크기 |
| AI 앱 연결, AI 권한 | AI 앱 등록, 사이트마다 AI가 할 수 있는 일 |
| 방문 기록과 쿠키 | 기록 남기기와 지우기, 쿠키와 로그인 지우기 |
| 보안 업데이트 | macOS와 Safari의 밀린 업데이트 |
| 확장 프로그램, 단축키, 정보 | 광고 차단과 확장, 모든 단축키, 앱 버전 |

## 북마크로 바로 가기

북마크 패널(⌥⌘B)에서 북마크를 오른쪽 클릭하고 **키워드 정하기…**로 짧은 말(예: `home`)을 정하면, 주소창에 그 말을 치고 Enter를 눌러 바로 간다. 키워드가 없어도 북마크의 이름과 똑같이 치면 간다. 그 말을 검색하려면 앞에 `?`를 붙인다. 파이어폭스에서 정한 키워드는 북마크를 가져올 때 함께 온다. 검색어를 끼우는 키워드(`%s`)와 글을 보내는 키워드, 이미 쓰는 말, `. / : ? # %`가 든 말은 빠진다.

## AI 앱 연결

메뉴 막대의 **wi browser → AI 앱 연결…**에서 Claude Desktop, Claude Code, Codex의 **연결**을 누른다. 앱을 옮겼으면 같은 창에서 **이 앱으로 바꾸기**를 누른다.

다른 MCP 클라이언트에는 `/Applications/WiBrowser.app/Contents/MacOS/wi-mcp`를 stdio 서버로 등록한다. 브라우저가 켜져 있어야 한다.

## 개발

`WiBrowser.xcodeproj`를 Xcode로 열고 **⌘R**로 실행한다. 처음 한 번은 Signing & Capabilities에서 자기 팀을 고른다. 이때는 탭, 로그인, 권한, 다운로드를 `build/xcode`에 따로 두므로, 설치한 앱을 쓰면서 함께 띄울 수 있다. AI 앱 설정도 건드리지 않는다.

다른 사람에게 나눠 줄 앱은 Product → Archive로 만든다. 공증에는 Developer ID 인증서가 필요하고, Xcode가 만들어 준다.

명령줄로 만들 때:

```bash
scripts/bundle.sh && open -g build/WiBrowser.app
```

## 문서

| 문서 | 내용 |
|---|---|
| [PRD](docs/PRD.md) | 무엇을, 왜 만드는가 |
| [ARCHITECTURE](docs/ARCHITECTURE.md) | 구성 요소와 데이터 흐름 |
| [MCP_TOOLS](docs/MCP_TOOLS.md) | AI에게 주는 도구 규격 |
| [SAFETY](docs/SAFETY.md) | 권한, 승인, 개인정보 규칙 |
| [ROADMAP](docs/ROADMAP.md) | 단계와 완료 기준 |
| [ADR](docs/adr/) | 주요 결정과 이유 |
| [조사 기록](docs/research/2026-12-29-ai-browsers.md) | 기존 오픈소스 비교와 실측 |
| [AGENTS](AGENTS.md) | AI 개발자용 작업 지침 |

## 라이선스

[MIT](LICENSE)
