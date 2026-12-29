# 0003. closed shadow DOM은 월드 설정으로 읽는다

- 상태: 채택
- 날짜: 2026-12-29

## 결정
페이지를 읽는 `WKContentWorld`에 closed shadow root 접근을 켠다.

- macOS 27 이상: 공식 API `WKContentWorld.Configuration.allowAccessingClosedShadowRoots`
- macOS 26: 비공개 클래스 `_WKContentWorldConfiguration`. 있는지 실행 중에 확인하고, 없으면 일반 월드를 쓴다.

## 이유
- 페이지의 `attachShadow`를 바꿔치기하는 방법은 페이지가 알아챌 수 있고 사이트를 깨뜨릴 수 있다.
- macOS 26.7.4에서 읽기와 클릭이 모두 되는 것을 확인했다.

## 대가
- 비공개 API는 macOS 업데이트로 사라질 수 있다. 그때는 closed shadow DOM만 못 읽고 나머지는 동작한다.
- App Store에 낼 수 없다. 배포 계획에 없다.
- 최소 버전을 macOS 27로 올리면 비공개 코드를 지운다.
