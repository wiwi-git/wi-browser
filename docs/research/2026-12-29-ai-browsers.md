# AI 브라우저 조사 (2026-12-29)

## 참고한 프로젝트

| 프로젝트 | 구성 | 라이선스 | 배울 점 |
|---|---|---|---|
| [BrowserOS neo](https://github.com/browseros-ai/BrowserOS) | Chromium 계열 | AGPL-3.0 | AI별 탭 그룹, 짧은 스냅샷, 사용자에게 넘기기 |
| [Tiller](https://github.com/sorrycc/Tiller) | Swift/AppKit + CEF | MIT | 네이티브 UI, stdio MCP + 소켓 |
| [mcp-browser](https://github.com/brainfuel/mcp-browser) | Swift + WKWebView | MIT | 가장 비슷한 구조. 클릭은 JavaScript 방식 |
| [cmux](https://github.com/manaflow-ai/cmux) | Swift + WKWebView | GPL-3.0 이상 | WKWebView 네이티브 입력. **코드 복사 금지** |
| [agent-browser](https://github.com/vercel-labs/agent-browser) | Rust, CDP | Apache-2.0 | `snapshot` → ref → `click` 흐름 |
| [alohajet](https://github.com/AlohaBrowser/alohajet-cli) | Swift, CDP | Apache-2.0 | 페이지에서 계산해 유지되는 ref |

## 실측
Tiller 0.5.4와 BrowserOS neo 0.54.0.7을 macOS 26.7.4, Apple Silicon, 메모리 16GB에서 격리 실행했다. 자체 MCP 클라이언트로 각각 한 번씩 조작한 값이라 대략적인 비교로만 쓴다.

| 항목 | Tiller | neo |
|---|---|---|
| 클릭, 타이핑 `isTrusted` | true | true |
| 드롭다운 선택 `isTrusted` | false | false |
| 시스템 포인터 이동 | 없음 | 없음 |
| 다른 도메인 iframe | 못 읽음 | 성공 |
| closed shadow DOM | 못 읽음 | 성공 |
| 위키백과 '서울특별시' | 86,377자 | 32,153자 (본문 생략) |
| Hacker News | 29,807자 | 8,503자 |
| 네이버 첫 읽기 | 요소 3개 (로딩 전) | 10,309자 |
| 조작 한 번 | 0.01~0.26초 | 약 0.7초 |
| 앱 크기 | 270MB | 432MB |
| 프로세스 메모리 합계 (탭 7~8개) | 1.7GB | 2.9GB |

메모리는 공유분이 중복된 RSS 합계다.

## 설계에 반영한 점
- iframe, shadow DOM, 늦은 로딩을 완료 기준에 넣었다.
- 스냅샷에 글자 수 한도를 뒀다.
- neo는 첫 실행 때 AI 앱 연결과 스킬 설치를 자동으로 했다 → 우리는 버튼을 눌렀을 때만 한다.
- neo는 종료 후에도 서버가 남았다 → 남는 프로세스가 없어야 한다.
- Tiller 패널의 AI는 브라우저 도구를 묻지 않고 쓴다 → 승인을 앱이 강제한다.

## 확인하지 못한 것
로그인이 필요한 사이트, Claude와 Codex를 직접 연결한 작업, mcp-browser와 cmux의 실제 실행.
