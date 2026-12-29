# 0001. 엔진은 WebKit(WKWebView)

- 상태: 채택. 0단계 결과로 재확인
- 날짜: 2026-12-29

## 결정
Chromium(CEF) 대신 macOS의 WKWebView를 쓴다.

## 이유
- Swift만으로 만들 수 있고 앱이 가볍다.
- 엔진 보안 업데이트를 OS가 맡는다. 비교한 Tiller는 CEF가 최신 Chromium보다 네 버전 뒤처져 있었다.
- CEF 기본 빌드는 H.264와 AAC를 재생하지 못해 별도 빌드가 필요하다.
- WKWebView에 네이티브 입력을 보내는 방식은 cmux가 이미 쓰고 있다.

## 대가
- CDP가 없어 스냅샷, 입력, 대기를 직접 만들어야 한다. AI 조작의 완성도는 Chromium 쪽이 유리하다.
- 네트워크 가로채기와 요청 목록을 쓰기 어렵다.
- Chrome 확장과 일부 Chrome 전용 사이트를 지원하지 못한다.
- Google 로그인이 막힐 수 있다.

## 다시 볼 조건
로드맵 0단계의 판정 기준을 통과하지 못할 때. 그때의 대안은 Swift UI + CEF다.
