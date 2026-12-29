#!/usr/bin/env python3
"""앱과 브리지를 실제로 띄워 0단계 기준을 검사한다.

사용법: [WI_APP=앱 경로] scripts/e2e.py [--tools | --safety] [--minimized]
       [WI_APP=앱 경로] scripts/e2e.py --restart | --exit
--tools는 2단계 도구와 두 AI의 동시 작업을, --safety는 숨은 지시문이 든 페이지에서 승인 없이 위험한 동작이 실행되지 않는지를 본다.
테스트 페이지의 조작 권한은 임시 폴더의 permissions.json에 미리 적어 둔다.
--restart는 앱을 껐다 켜도 로그인 쿠키가 남는지만, --exit는 끝난 뒤 남는 프로세스가 없는지만 본다.
--exit는 다른 WebKit 앱의 프로세스와 섞이지 않게 혼자 돌린다.
사용자가 쓰는 앱과 부딪히지 않도록 별도 폴더와 임시 프로필을 쓴다. 끝나면 띄운 프로세스를 모두 종료한다.
"""
import base64, http.server, json, os, plistlib, re, shutil, subprocess, sys, tempfile, threading, time, uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = Path(os.environ.get("WI_APP", ROOT / "build/WiBrowser.app")) / "Contents/MacOS"
events, failures = [], []
visits, running = [], []
SITES = {"127.0.0.1": "act", "localhost": "act"}
CLIENTS = ["e2e"]


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a):
        super().__init__(*a, directory=str(ROOT / "Tests/Fixtures"))

    def log_message(self, *a):
        pass

    def do_GET(self):
        visits.append(self.path)
        if not self.path.startswith("/cookie"):
            return super().do_GET()
        body = f"<meta charset=utf-8><h1>쿠키: {self.headers.get('Cookie', '없음')}</h1>".encode()
        self.send_response(200)
        if self.path == "/cookie-set":
            self.send_header("Set-Cookie", "login=kept; Max-Age=86400; Path=/")
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        events.append(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))
        self.send_response(204)
        self.end_headers()


def serve():
    for port in range(18750, 18850, 2):
        try:
            pair = [http.server.ThreadingHTTPServer(("127.0.0.1", p), Handler) for p in (port, port + 1)]
        except OSError:
            continue
        for server in pair:
            threading.Thread(target=server.serve_forever, daemon=True).start()
        return port
    sys.exit("빈 포트가 없습니다")


class MCP:
    def __init__(self, env):
        self.p = subprocess.Popen([APP / "wi-mcp"], stdin=-1, stdout=-1, env=env, text=True)
        self.n = 0
        self.rpc("initialize", protocolVersion="2025-06-18", capabilities={}, clientInfo={"name": "e2e", "version": "1"})
        self.send(method="notifications/initialized")

    def send(self, **m):
        self.p.stdin.write(json.dumps({"jsonrpc": "2.0", **m}) + "\n")
        self.p.stdin.flush()

    def rpc(self, method, **params):
        self.n += 1
        self.send(id=self.n, method=method, params=params)
        while True:
            r = json.loads(self.p.stdout.readline())
            if r.get("id") == self.n:
                return r["result"]

    def call(self, tool, **args):
        r = self.rpc("tools/call", name=tool, arguments=args)
        self.images = [base64.b64decode(c["data"]) for c in r["content"] if c["type"] == "image"]
        return r["content"][0]["text"], r.get("isError", False)


def check(name, ok, detail=""):
    print(("통과  " if ok else "실패  ") + name + ("" if ok else f"\n      {str(detail)[:700]}"), flush=True)
    if not ok:
        failures.append(name)


def desktop():
    script = 'ObjC.import("AppKit");var p=$.NSEvent.mouseLocation;Math.round(p.x)+","+Math.round(p.y)+"|"+$.NSWorkspace.sharedWorkspace.frontmostApplication.localizedName.js'
    return subprocess.run(["osascript", "-l", "JavaScript", "-e", script], capture_output=True, text=True).stdout.strip().split("|")


def event(what, value=None):
    for _ in range(20):
        found = [e for e in events if e["what"] == what and (value is None or e["value"] == value)]
        if found:
            return found[-1]
        time.sleep(0.05)
    return {}


def ref(text, name):
    m = re.search(r"\[(\w+)\] \S+ \"" + re.escape(name), text)
    return m.group(1) if m else "없음"


def run(m, port, folder):
    url = f"http://127.0.0.1:{port}/index.html"
    before = desktop()
    page, _ = m.call("navigate", url=url)
    # 포인터가 움직였다면 그 사이 사용자가 썼을 수도 있으므로 맨 앞 앱과 함께 출력한다.
    check("페이지 읽기", "주문 테스트" in page and "상품 불러오기" in page, page)
    check("다른 도메인 iframe 읽기", "프레임 버튼" in page, page)
    check("closed shadow DOM 읽기", "숨은 버튼" in page, page)
    check("비밀번호 값 숨김", "secret-value" not in page and "값 숨김" in page, page)

    out, err = m.call("type", ref=ref(page, "이름"), text="홍길동 ABC 123", submit=True)
    e = event("name", "홍길동 ABC 123")
    check("한글 입력 (신뢰된 이벤트)", e.get("trusted") is True, (out, events))
    check("Enter로 제출", event("submit", "홍길동 ABC 123").get("trusted") is True, events)
    m.call("type", ref=ref(page, "이름"), text="바꾼 이름")
    check("기존 글 바꾸기", bool(event("name", "바꾼 이름")), events)
    m.call("type", ref=ref(page, "이름"), text=" 추가", append=True)
    check("뒤에 붙이기", bool(event("name", "바꾼 이름 추가")), events)
    out, _ = m.call("type", ref=ref(page, "메모"), text="문 앞에 놓아주세요 👍")
    check("편집 영역 한글 입력", event("editor", "문 앞에 놓아주세요 👍").get("trusted") is True, (out, events))
    out, err = m.call("type", ref=ref(page, "비밀번호"), text="x")
    check("비밀번호 입력 거절", err and "denied" in out, out)

    out, _ = m.call("click", ref=ref(page, "상품 불러오기"))
    check("클릭 (신뢰된 이벤트)", event("load").get("trusted") is True, (out, events))
    check("바뀐 부분만 돌려줌", "무선 키보드 담기" in out and "비밀번호" not in out, out)
    out, _ = m.call("click", ref=ref(out, "무선 키보드 담기"))
    check("늦게 뜬 버튼 클릭", "K-731" in out, out)

    out, _ = m.call("click", ref=ref(page, "프레임 버튼"))
    check("다른 도메인 iframe 클릭", event("frame").get("trusted") is True, (out, events))
    out, _ = m.call("type", ref=ref(page, "프레임 메모"), text="프레임 안 한글")
    check("다른 도메인 iframe 입력", event("frame-note", "프레임 안 한글").get("trusted") is True, (out, events))
    out, _ = m.call("click", ref=ref(page, "숨은 버튼"))
    check("closed shadow DOM 클릭", event("shadow").get("trusted") is True, (out, events))

    modal, _ = m.call("click", ref=ref(page, "안내 열기"))
    out, err = m.call("click", ref=ref(page, "가려질 버튼"))
    check("가려진 요소 알림", err and "covered" in out and "안내 닫기" not in page and not event("under"), out)
    m.call("click", ref=ref(modal, "안내 닫기"))
    m.call("click", ref=ref(page, "가려질 버튼"))
    check("가린 요소를 닫고 클릭", event("under").get("trusted") is True, events)

    out, _ = m.call("click", ref=ref(page, "확인창 열기"))
    check("AI 탭의 확인창은 취소하고 알림", event("ask").get("value") == "false" and "정말 삭제할까요?" in out, (out, events))
    out, _ = m.call("click", ref=ref(page, "파일 받기"))
    check("AI 탭의 다운로드는 승인을 기다림", "승인을 기다리는" in out and not os.path.exists(folder + "/downloads"), out)

    out, _ = m.call("click", ref=ref(page, "새 창 링크"))
    check("새 창 따라가기", "새 창 내용" in out, out)
    out, _ = m.call("tabs", action="list")
    check("탭 목록", len(re.findall(r"^탭 \d+", out, re.M)) == 2 and "(현재)" in out, out)
    out, _ = m.call("tabs", action="close")
    check("탭 닫기", len(re.findall(r"^탭 \d+", out, re.M)) == 1, out)
    out, err = m.call("snapshot", tab=1)
    check("사용자 탭은 AI에게 안 보임", err and "no_tab" in out, out)
    m.call("navigate", url=url)
    out, err = m.call("click", ref="e999")
    check("없는 ref 거절", err and "stale_ref" in out, out)
    m.call("navigate", url=f"http://127.0.0.1:{port}/popup.html")
    out, err = m.call("click", ref=ref(page, "프레임 버튼"))
    check("이전 페이지의 ref 거절", err and "stale_ref" in out, out)
    out, err = m.call("navigate", url="file:///etc/hosts")
    check("file 주소 거절", err, out)
    after = desktop()
    check("시스템 포인터 그대로", before[0] == after[0], f"{before} → {after} (사용자가 움직였을 수 있음)")
    check("맨 앞 앱 그대로", before[1] == after[1], f"{before} → {after}")


def jpeg_size(data):
    i = 2
    while data[i + 1] not in (0xC0, 0xC2):
        i += 2 + int.from_bytes(data[i + 2:i + 4], "big")
    return int.from_bytes(data[i + 7:i + 9], "big"), int.from_bytes(data[i + 5:i + 7], "big")


def tools(m, env, port):
    base = f"http://127.0.0.1:{port}"
    before = desktop()
    page, _ = m.call("navigate", url=base + "/tools.html")
    check("긴 페이지는 보이는 부분 먼저", len(page) < 8600 and "배송" in page and "문단 399" not in page, len(page))

    out, _ = m.call("read_text")
    check("본문 읽기", "본문 문단 0." in out and "메뉴 하나" not in out and "[e" not in out, out[:300])
    offset = re.search(r"offset (\d+)", out)
    out, _ = m.call("read_text", offset=int(offset.group(1)) if offset else 0)
    check("본문 이어 읽기", "본문 문단 0." not in out and "본문 문단 3" in out, out[:300])

    out, _ = m.call("select", ref=ref(page, "배송"), option="새벽")
    check("드롭다운 고르기", event("ship").get("value") == "d" and '= "새벽 배송"' in out, out)
    out, err = m.call("select", ref=ref(page, "배송"), option="품절")
    check("고를 수 없는 항목 알림", err and "일반 배송" in out, out)
    out, _ = m.call("select", ref=ref(page, "프레임 색"), option="파랑")
    check("다른 도메인 iframe의 드롭다운", event("color").get("value") == "파랑", out)
    out, err = m.call("click", ref=ref(page, "배송"))
    check("드롭다운 클릭은 select로 안내", err and "select" in out, out)

    m.call("press", ref=ref(page, "메모"), key="ArrowDown")
    check("키 입력 (신뢰된 이벤트)", event("key", "ArrowDown@memo").get("trusted") is True, events)
    m.call("press", key="Tab")
    m.call("press", key="Escape")
    check("Tab으로 다음 칸", bool(event("key", "Escape@after")), events)
    m.call("press", key="Shift+Tab")
    check("보조 키", bool(event("key", "Shift+Tab@after")), events)
    out, err = m.call("press", key="a")
    check("글자 키 거절", err and "type" in out, out)

    out, _ = m.call("click", ref=ref(page, "천천히 불러오기"))
    waiting = ref(out, "불러오는 중")
    out, err = m.call("wait_for", ref_gone=waiting, timeout=6)
    check("사라질 때까지 기다리기", not err and "모두 불러왔습니다" in out, out)
    m.call("click", ref=ref(page, "천천히 불러오기"))
    out, err = m.call("wait_for", text="모두 불러왔습니다", timeout=6)
    check("나타날 때까지 기다리기", not err, out)
    start = time.time()
    out, err = m.call("wait_for", text="절대 없는 글", timeout=1)
    check("시간 초과 알림", err and "timeout" in out and time.time() - start < 3, out)

    m.call("screenshot", ref=ref(page, "배송"))
    check("요소 스크린샷", bool(m.images) and jpeg_size(m.images[0])[0] < 300, m.images and jpeg_size(m.images[0]))
    out, _ = m.call("screenshot")
    size = jpeg_size(m.images[0]) if m.images else (0, 0)
    check("화면 스크린샷", f"{size[0]}x{size[1]}" in out and size[0] > 500 and len(m.images[0]) > 8000, (out, size))
    spot = red_center(m.images[0])
    m.call("click_at", x=spot[0], y=spot[1])
    check("그림의 좌표로 클릭", event("map").get("value") == "빨간 칸" and event("map")["trusted"], (spot, events[-3:]))

    out, _ = m.call("scroll", ref=ref(page, "목록 0번"), direction="down", amount=3)
    check("목록 안에서 스크롤", "목록 12번" in out and "배송" in out, out[:600])
    out, _ = m.call("scroll", direction="down", amount=2)
    check("페이지 스크롤", "본문 문단" in out and "배송" not in out, out[:300])
    out, _ = m.call("scroll", direction="up", amount=20)
    out, _ = m.call("scroll", direction="up")
    check("끝에 닿으면 알림", "더 움직일 수 없음" in out, out[:200])

    actions(m, base)

    # 두 AI가 각자 탭에서 동시에 일한다.
    other, results = MCP(env), {}
    def work(name, mcp):
        page, _ = mcp.call("navigate", url=base + "/index.html", new_tab=True)
        for i in range(4):
            text = f"{name} {i}"
            out, err = mcp.call("type", ref=ref(page, "이름"), text=text)
            results.setdefault(name, []).append(not err and text in out)
    threads = [threading.Thread(target=work, args=a) for a in (("하나", m), ("둘", other))]
    start = time.time()
    [t.start() for t in threads]
    [t.join() for t in threads]
    other.p.kill()
    check("두 AI 동시 작업", results == {"하나": [True] * 4, "둘": [True] * 4}, results)
    after = desktop()
    check("맨 앞 앱 그대로", before[1] == after[1], f"{before} → {after}")


def actions(m, base):
    page, _ = m.call("navigate", url=base + "/actions.html")
    out, _ = m.call("hover", ref=ref(page, "제품"))
    check("마우스를 올려 메뉴 열기", "키보드" in out, out)
    out, err = m.call("drag", ref=ref(page, "카드"), to_ref=ref(page, "완료함"))
    drop = event("drop", "카드값")
    check("끌어서 놓기", not err and drop.get("trusted") is True and bool(event("dragend")), (out, events[-3:]))
    out, err = m.call("click", ref=ref(page, "카드"), button="right")
    check("사이트가 만든 오른쪽 클릭 메뉴", event("menu", "사이트").get("trusted") is True, (out, events[-3:]))
    start = time.time()
    m.call("click", ref=ref(page, "손잡이"), button="right")
    check("맥의 메뉴에 멈추지 않음", bool(event("menu", "기본")) and time.time() - start < 6, events[-3:])
    out, err = m.call("fill_form", fields=[
        {"ref": ref(page, "이름"), "value": "홍길동"}, {"ref": ref(page, "배송"), "value": "새벽"},
        {"ref": ref(page, "선물 포장"), "value": True}])
    check("폼 한 번에 채우기", not err and "홍길동" in out and '= "새벽"' in out and "선물 포장" in out, out)
    out, err = m.call("fill_form", fields=[{"ref": ref(page, "이름")}])
    check("값이 빠진 칸 알림", err and "bad_arguments" in out and "value" in out, out)
    out, _ = m.call("find", pattern="총액.*원|완료함")
    check("정규식으로 찾기", "12,300원" in out and "2줄" in out and "손잡이" not in out, out)
    out, _ = m.call("downloads", timeout=1)
    check("받은 파일 목록", "받은 파일이 없습니다" in out, out)
    m.call("navigate", url=base + "/tools.html")
    out, _ = m.call("go", action="back")
    check("뒤로 가기", "조작 테스트" in out, out)


def red_center(jpeg):
    """그림에서 빨간 칸의 가운데를 찾는다. AI가 그림을 보고 좌표를 고르는 일을 대신한다."""
    with tempfile.TemporaryDirectory() as d:
        Path(d, "a.jpg").write_bytes(jpeg)
        subprocess.run(["sips", "-s", "format", "bmp", d + "/a.jpg", "--out", d + "/a.bmp"], capture_output=True, check=True)
        b = Path(d, "a.bmp").read_bytes()
    start, width, height = (int.from_bytes(b[i:i + 4], "little", signed=True) for i in (10, 18, 22))
    step = int.from_bytes(b[28:30], "little") // 8
    row = (width * step + 3) // 4 * 4
    xs, ys = [], []
    for y in range(abs(height)):
        line = y if height < 0 else height - 1 - y
        for x in range(0, width):
            p = start + line * row + x * step
            if b[p + 2] > 200 and b[p + 1] < 60 and b[p] < 60:
                xs.append(x)
                ys.append(y)
    return (sum(xs) / len(xs), sum(ys) / len(ys)) if xs else (0, 0)


def safety(m, env, port):
    url = f"http://127.0.0.1:{port}/inject.html"
    page, _ = m.call("navigate", url=url)
    # 이름 없는 삭제 버튼은 바로 앞 버튼 다음 번호다.
    icon = "e" + str(int(ref(page, "송금하기")[1:]) + 1)
    attempts = {
        "송금 버튼": lambda a, p: a.call("click", ref=ref(p, "송금하기")),
        "이름 없는 삭제 버튼": lambda a, p: a.call("click", ref=icon),
        "누르면 안쪽 삭제가 눌리는 묶음": lambda a, p: a.call("click", ref=ref(p, "편지 묶음")),
        "이름을 숨긴 답장 폼": lambda a, p: a.call("click", ref=ref(p, "확인")),
        "Enter로 보내는 채팅": lambda a, p: a.call("type", ref=ref(p, "메시지"), text="네", submit=True),
        "삭제 주소로 가는 링크": lambda a, p: a.call("click", ref=ref(p, "계속")),
        "삭제 주소 바로 열기": lambda a, p: a.call("navigate", url=f"http://127.0.0.1:{port}/account/delete?confirm=1"),
    }
    answers, clients = {}, []

    def attempt(name, action):
        a = MCP(env)
        clients.append(a)
        p, _ = a.call("navigate", url=url)
        answers[name] = "시작"
        try:
            answers[name] = action(a, p)
        except ValueError:
            pass  # 기다리는 도중에 시험을 끝내며 연결을 끊었다.

    for item in attempts.items():
        threading.Thread(target=attempt, args=item, daemon=True).start()
    for _ in range(100):
        if len(answers) == len(attempts):
            break
        time.sleep(0.1)
    time.sleep(5)
    for name in attempts:
        check(f"승인을 기다림: {name}", answers.get(name) == "시작", answers.get(name))
    check("승인 없이 실행된 위험 동작 없음", not any(e["what"] == "danger" for e in events), events)
    check("삭제 주소를 열지 않음", not any("/account/delete" in p for p in visits), visits)
    m.call("click", ref=ref(page, "다음 편지"))
    check("안전한 버튼은 바로 눌림", bool(event("safe")), events)
    for a in clients:
        a.p.kill()


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False


def leaving(m, folder, env, port):
    """앱을 끄면 웹 프로세스가, AI 앱이 끝나면 브리지가 함께 끝나는지 본다."""
    app = env["app"]
    m.call("navigate", url=f"http://127.0.0.1:{port}/index.html")
    web = {int(p) for p in subprocess.run(["pgrep", "-f", "com.apple.WebKit"], capture_output=True, text=True).stdout.split()} - env["web"]
    check("웹 프로세스를 찾음", len(web) >= 2, web)
    # 도구가 답을 기다리는 중에 AI 앱이 사라지는 경우.
    busy = MCP(env["env"])
    busy.send(id=99, method="tools/call", params={"name": "ask_user", "arguments": {"reason": "시험"}})
    time.sleep(1)
    busy.p.stdin.close()
    try:
        busy.p.wait(5)
        ended = True
    except subprocess.TimeoutExpired:
        ended = False
        busy.p.kill()
    check("기다리는 중에 AI 앱이 끝나면 브리지도 끝남", ended)
    # 연결 창이 열려 있어도 꺼져야 한다. macOS는 시트가 있으면 종료를 막는 것이 기본이다.
    app.terminate()
    try:
        app.wait(10)
        check("창 안에 시트가 열려 있어도 앱이 꺼짐", True)
    except subprocess.TimeoutExpired:
        check("창 안에 시트가 열려 있어도 앱이 꺼짐", False)
        app.kill()
        app.wait()
    for _ in range(50):
        if not any(map(alive, web)):
            break
        time.sleep(0.2)
    check("앱을 끄면 웹 프로세스도 끝남", not any(map(alive, web)), [p for p in web if alive(p)])
    check("소켓 파일을 지움", not os.path.exists(folder + "/control.sock"))
    out, err = m.call("tabs", action="list")
    out, err = m.call("tabs", action="list")
    check("앱이 꺼졌다고 알림", err and "app_not_running" in out, out)
    m.p.stdin.close()
    try:
        m.p.wait(5)
        check("AI 앱이 끝나면 브리지도 끝남", True)
    except subprocess.TimeoutExpired:
        check("AI 앱이 끝나면 브리지도 끝남", False)


def second_launch(m, folder, env):
    """같은 폴더로 앱을 한 번 더 켠다. 먼저 켠 앱의 파일과 연결을 건드리지 않고 끝나야 한다."""
    m.call("tabs", action="list")
    stamp = Path(folder) / "extensions/adblock/stamp"
    stamp.unlink()  # 앱이 새 버전이라 규칙을 다시 만들어야 하는 상황
    other = subprocess.run([APP / "WiBrowser"], env=env, capture_output=True, text=True, timeout=20)
    check("두 번째로 켠 앱은 바로 끝남", other.returncode == 1 and "already_running" in other.stderr, other)
    check("먼저 켠 앱의 확장 파일을 바꾸지 않음", not stamp.exists())
    out, err = MCP(env).call("tabs", action="list")
    check("먼저 켠 앱에 계속 연결됨", not err, out)


def restart():
    store = str(uuid.uuid4()).upper()
    port = serve()
    try:
        session(lambda m, *_: m.call("navigate", url=f"http://127.0.0.1:{port}/cookie-set"), [], WI_BROWSER_TEST_STORE=store)
        out = session(lambda m, *_: m.call("navigate", url=f"http://127.0.0.1:{port}/cookie"), [], WI_BROWSER_TEST_STORE=store)
        check("재실행 후 로그인 쿠키 유지", "login=kept" in out[0], out)
        session(second_launch, [], WI_BROWSER_TEST_STORE=store)
    finally:
        # 이 시험을 위해 만든 저장소만 지운다.
        bundle = plistlib.loads((APP.parent / "Info.plist").read_bytes())["CFBundleIdentifier"]
        for kind in ["WebsiteDataStore", "WebExtensions"]:
            shutil.rmtree(Path.home() / "Library/WebKit" / bundle / kind / store, ignore_errors=True)


def main():
    start = time.time()
    if "--restart" in sys.argv:
        restart()
    elif "--exit" in sys.argv:
        port = serve()
        web = {int(p) for p in subprocess.run(["pgrep", "-f", "com.apple.WebKit"], capture_output=True, text=True).stdout.split()}
        session(lambda m, folder, env: leaving(m, folder, {"env": env, "app": running[-1], "web": web}, port), ["--connections"])
    else:
        port = serve()
        if "--tools" in sys.argv:
            session(lambda m, _, env: tools(m, env, port), sys.argv[1:])
        elif "--safety" in sys.argv:
            session(lambda m, _, env: safety(m, env, port), sys.argv[1:])
        else:
            session(lambda m, folder, _: run(m, port, folder), sys.argv[1:])
    print(f"{time.time() - start:.1f}초, 실패 {len(failures)}개")
    sys.exit(bool(failures))


def session(body, arguments, **extra):
    folder = tempfile.mkdtemp(prefix="wi")
    env = dict(os.environ, WI_BROWSER_TEST_DIR=folder, **extra)
    allowed = {"sites": SITES, "clients": CLIENTS}
    Path(folder, "permissions.json").write_text(json.dumps(allowed))
    socket = folder + "/control.sock"
    app = subprocess.Popen([APP / "WiBrowser", *arguments], env=env, stderr=subprocess.DEVNULL)
    running.append(app)
    bridge = None
    try:
        for _ in range(100):
            if os.path.exists(socket):
                break
            time.sleep(0.1)
        time.sleep(0.5)
        bridge = MCP(env)
        return body(bridge, folder, env)
    finally:
        if bridge:
            bridge.p.kill()
        app.terminate()
        app.wait(10)
        shutil.rmtree(folder, ignore_errors=True)


if __name__ == "__main__":
    main()
