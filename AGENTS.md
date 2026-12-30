# 작업 지침

맥 네이티브 AI 브라우저. Swift 6, AppKit/SwiftUI, WKWebView, MCP. 최소 macOS 26.

## 시작할 때
1. `docs/ROADMAP.md`에서 현재 단계를 확인한다. 그 단계 밖의 기능은 만들지 않는다.
2. 도구를 바꾸면 `docs/MCP_TOOLS.md`, 권한이나 데이터 흐름을 바꾸면 `docs/SAFETY.md`를 먼저 읽는다.
3. `docs/adr/`의 결정을 뒤집으려면 새 ADR을 쓰고 사용자 확인을 받는다.

## 반드시 지킬 것
- **입력은 네이티브 이벤트로 보낸다.** JavaScript `dispatchEvent`나 `el.click()`으로 클릭과 타이핑을 흉내 내지 않는다. 드롭다운(`<select>`)만 예외다.
- **시스템 마우스 포인터를 움직이지 않고, 앱을 앞으로 가져오지 않는다.**
- **권한 검사는 앱 안에서 한다.** 브리지나 AI가 보낸 "승인됨" 값을 믿지 않는다.
- **비밀번호 칸의 값은** 도구 결과, 로그, 스크린샷 어디에도 남기지 않는다.
- **다른 앱의 설정 파일은** 사용자가 버튼을 눌렀을 때만, 백업한 뒤 바꾼다.
- **GPL/AGPL 코드를 복사하지 않는다.** cmux(GPL)와 BrowserOS(AGPL)는 동작 방식만 참고한다.

## 코드
- 계층과 기능을 더할 곳은 `docs/ARCHITECTURE.md`를 따른다. 아래 계층에서 위 계층의 타입을 쓰지 않는다.
- 입력 함수가 요구하는 `InputPermit`은 `PolicyGate`에서만 만든다.
- UI와 WKWebView 접근은 `@MainActor`.
- 페이지에 넣는 스크립트는 전용 `WKContentWorld`에서 실행한다.
- 외부 의존성은 MCP Swift SDK만 쓴다. 추가하려면 ADR을 쓴다.
- 오류는 AI가 다음 행동을 정할 수 있게 쓴다. 예: `stale_ref: 페이지가 바뀌었습니다. snapshot을 다시 호출하세요.`

## 완료 조건
- 빌드와 테스트가 통과한다.
- 화면이나 조작을 바꿨으면 앱을 실제로 띄워 확인한다. 확인하지 못했으면 그렇게 적는다.
- 바뀐 동작에 맞춰 문서를 고친다.

## 명령
- `WiBrowser.xcodeproj`는 사용자가 Xcode에서 실행하고 Archive할 때 쓴다. 자동 검증은 `Package.swift`와 스크립트로 한다. 새 소스 파일은 폴더에 넣으면 양쪽에 들어가지만, 타깃이나 외부 패키지를 바꾸면 둘 다 고친다. 번들 ID와 버전은 프로젝트에 적힌 값 하나를 스크립트도 쓴다. 번들 ID를 바꾸면 웹 로그인 저장 위치가 달라져 다시 로그인해야 한다.
- 앱 만들기: `scripts/bundle.sh [debug|release]` → `build/WiBrowser.app`. 개발용은 이 맥의 링크를 받지 않도록 `scripts/Info-Debug.plist`를 쓴다. `Info.plist`를 고치면 둘 다 고친다(시험이 비교한다).
- 앱 아이콘: `Sources/WiBrowser/AppIcon.icon`. Xcode에 든 Icon Composer로 열어 고친다. 두 사람이 획 하나를 함께 써서 w(we), 옆의 한 사람이 i이고, 머리 셋은 브라우저 창의 버튼 셋이다.
- 보이는 이름은 "wi browser"다(`Info.plist`의 CFBundleName과 `Sources/WiBrowser/ko.lproj`). 앱 파일 `WiBrowser.app`과 MCP 서버 이름 `wi-browser`는 사용자의 AI 앱 설정에 적혀 있어 바꾸면 연결이 끊긴다.
- 단위 테스트: `swift test`
- 실제 앱 검증: `scripts/e2e.py`, 2단계 도구는 `--tools`, 승인과 숨은 지시문은 `--safety`, 창을 최소화한 상태는 `--minimized`(함께 쓸 수 있음), 재실행 후 로그인 유지와 두 번 켜기는 `--restart`, 끝난 뒤 남는 프로세스는 `--exit`(다른 검증이 끝난 뒤 혼자). 먼저 앱을 만들어야 한다. 별도 폴더와 임시 프로필을 쓰므로 실행 중인 앱과 부딪히지 않는다.
- 사용자가 앱을 쓰는 중이면 끄지 말고 다른 곳에 만든다: `scripts/bundle.sh debug <경로>/Wi.app`, `WI_APP=<경로>/Wi.app scripts/e2e.py`
- 화면 캡처: 앱을 `--on-top`으로 띄운다. AI 커서를 찍으려면 `--follow-ai`를 더한다. 가려진 창은 웹페이지가 비어 보인다.
- 배포용 앱과 설치: `scripts/release.sh [--install]`. 설치는 사용자가 요청할 때만 한다.
- 앱 띄우기: `open -g build/WiBrowser.app`

입력, 읽기, 탭 배치를 바꾸면 e2e를 기본과 `--tools` 각각 두 조건 모두 돌린다. 권한이나 승인을 바꾸면 `--safety`도 돌린다.
