# wi-browser

AI와 사용자가 같은 화면을 보며 함께 쓰는 맥 네이티브 웹브라우저.

- AI(Claude, Codex 등)는 MCP로 페이지를 읽고 조작한다.
- 사용자는 AI가 무엇을 하는지 실시간으로 보고, 언제든 멈추거나 직접 조작한다.

**현재 상태:** 1단계. 탭, 주소창, 찾기, 다운로드, 탭 복원이 되는 브라우저에 AI 도구 5개(`navigate`, `snapshot`, `click`, `type`, `tabs`)가 붙어 있다. 남은 일은 [로드맵](docs/ROADMAP.md)에 있다.

개인 탭과 AI 탭은 로그인 상태를 나눠 쓴다. AI는 사용자의 탭을 볼 수 없다.

사이트별 권한과 승인은 아직 없다. **AI 프로필에는 중요한 계정으로 로그인하지 않는다.**

## 실행

```bash
scripts/bundle.sh && open -g build/WiBrowser.app
```

AI에는 `build/WiBrowser.app/Contents/MacOS/wi-mcp`를 stdio MCP 서버로 등록한다. 설정 없이 한 번만 써 보려면:

```bash
claude --mcp-config '{"mcpServers":{"wi-browser":{"command":"'"$PWD"'/build/WiBrowser.app/Contents/MacOS/wi-mcp"}}}'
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
