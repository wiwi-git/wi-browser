import Foundation

/// 앱에 들어 있는 첫 확장. 다른 확장과 똑같은 표준 확장이고, 파일은 앱이 만든다.
///
/// 널리 알려진 광고 서버와 한국 사이트의 광고는 여기에 직접 적고, 나머지는 내려받은 목록으로 채운다.
enum AdBlock {
    static let id = "adblock"

    /// 광고와 추적만 하는 서버. 다른 사이트 안에서 부를 때만 막는다. 하위 도메인도 포함한다.
    static let hosts = """
        doubleclick.net googlesyndication.com googleadservices.com googletagservices.com google-analytics.com
        adservice.google.com adservice.google.co.kr imasdk.googleapis.com
        amazon-adsystem.com adnxs.com criteo.com criteo.net taboola.com outbrain.com pubmatic.com rubiconproject.com
        openx.net casalemedia.com indexww.com smartadserver.com adsrvr.org advertising.com adform.net bidswitch.net
        sharethrough.com teads.tv 3lift.com yieldmo.com media.net contextweb.com gumgum.com sovrn.com lijit.com
        moatads.com adsafeprotected.com doubleverify.com scorecardresearch.com quantserve.com zedo.com
        propellerads.com popads.net popcash.net exoclick.com exosrv.com juicyads.com trafficjunky.net revcontent.com
        mgid.com adroll.com bluekai.com demdex.net krxd.net rlcdn.com agkn.com everesttech.net mathtag.com turn.com
        tapad.com serving-sys.com flashtalking.com innovid.com spotxchange.com spotx.tv tremorhub.com adcolony.com
        applovin.com inmobi.com mopub.com ads-twitter.com ads.linkedin.com ads.yahoo.com adtechus.com buysellads.com
        carbonads.com carbonads.net hotjar.com
        dable.io mobon.net mediacategory.com realclick.co.kr cauly.co.kr tenping.kr widerplanet.com
        interworksmedia.co.kr clickmon.co.kr ads-partners.coupang.com
        """.split(whereSeparator: \.isWhitespace).map(String.init)

    /// 같은 회사의 사이트에서 불러도 막는 광고 서버.
    static let ownHosts = ["ad.daum.net", "veta.naver.com"]
    static let paths = ["||t1.daumcdn.net/kas/", "||t1.daumcdn.net/adfit/", "||ssl.pstatic.net/tveta/"]

    static let selectors = [
        "ins.adsbygoogle", "[id^=\"google_ads_iframe\"]", "[id^=\"div-gpt-ad\"]", "amp-ad", ".kakao_ad_area",
        "[id^=\"taboola-\"]", ".trc_rbox_container", ".OUTBRAIN", "[id^=\"dablewidget_\"]",
        "iframe[src*=\"googlesyndication.com\"]", "iframe[src*=\"doubleclick.net\"]", "iframe[src*=\"//ad.daum.net\"]",
        "iframe[src*=\"ads-partners.coupang.com\"]",
    ]

    /// 확장의 파일들. `lists`는 내려받은 목록의 글이고, 없으면 직접 적은 것만 쓴다.
    @concurrent
    static func files(_ lists: [String]) async throws -> [String: Data] {
        let found = FilterRules(lists), selectors = selectors + found.selectors
        let rules = rules + found.rules(from: rules.count + 1)
        // 어느 사이트에선가 숨기지 말라고 한 것만 따로 둔다. 나머지까지 옮기면 그런 사이트에서 광고가 잠깐 보이고 느려진다.
        let disputed = Set(found.siteExceptions.values.joined()), plain = found.withoutCommon.union(found.withoutHiding)
        func css(_ selectors: [String]) -> Data { named(selectors.map(hiding).joined(separator: "\n")) }
        let sites: [String: Any] = [
            "disputed": selectors.filter(disputed.contains), "bySite": found.siteSelectors, "exceptions": found.siteExceptions.mapValues { $0.sorted() },
            "withoutCommon": found.withoutCommon.sorted(), "withoutHiding": found.withoutHiding.sorted(),
            "hiding": hiding("SELECTOR"), "hidingGroup": hiding("SELECTOR,").replacing("SELECTOR,", with: "SELECTOR"),
        ]
        // 웹페이지가 이 이름을 알면 숨긴 것을 모두 되살릴 수 있어 만들 때마다 바꾼다.
        let name = "data-" + UUID().uuidString.prefix(8).lowercased()
        func named(_ text: String) -> Data { Data(text.replacing("AD_OFF", with: name).utf8) }
        return [
            "manifest.json": try json(manifest(plain: plain.sorted(), disputed: plain.union(found.siteExceptions.keys).sorted())),
            "rules.json": try json(rules), "hide.css": css(selectors.filter { !disputed.contains($0) }), "disputed.css": css(selectors.filter(disputed.contains)),
            "sites.json": named(String(decoding: try json(sites), as: UTF8.self)),
            "hosts.js": Data(hostScript.utf8), "content.js": named(content), "background.js": Data(background.utf8),
            "popup.html": Data(popup.utf8), "popup.js": Data(popupScript.utf8),
        ]
    }

    /// 규칙 하나. 하나가 잘못돼도 나머지는 살도록 따로 적고, 쉼표로 묶은 것은 앞의 조건이 모두에 걸리게 감싼다.
    private static func hiding(_ selector: String) -> String {
        "html:not([AD_OFF]) \(selector.contains(",") ? ":is(\(selector))" : selector) { display: none !important; }"
    }

    static func write(_ files: [String: Data], to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for (name, data) in files { try data.write(to: folder.appending(path: name), options: .atomic) }
    }

    private static func json(_ value: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    /// `plain`은 공통으로 숨기지 않을 사이트, `disputed`는 그 밖에 예외가 하나라도 있는 사이트까지. 예외가 있는 사이트에서 남은 것은 background.js가 숨긴다.
    private static func manifest(plain: [String], disputed: [String]) -> [String: Any] {
        func hide(_ file: String, except sites: [String]) -> [String: Any] {
            // css_origin이 없으면 WebKit은 `<!doctype>`이 있는 페이지, 곧 거의 모든 사이트에 적용하지 않는다.
            var script: [String: Any] = ["matches": ["<all_urls>"], "css": [file], "css_origin": "user", "run_at": "document_start", "all_frames": true]
            if !sites.isEmpty { script["exclude_matches"] = sites.map { "*://*.\($0)/*" } }
            return script
        }
        return [
            "manifest_version": 3, "name": "광고 차단", "version": "1.0",
            "description": "알려진 광고와 추적 서버를 막고, 빈 광고 칸을 숨깁니다.",
            "permissions": ["declarativeNetRequest", "storage", "tabs", "scripting"], "host_permissions": ["<all_urls>"],
            "declarative_net_request": ["rule_resources": [["id": "ads", "enabled": true, "path": "rules.json"]]],
            "content_scripts": [
                hide("hide.css", except: plain), hide("disputed.css", except: disputed),
                ["matches": ["<all_urls>"], "js": ["hosts.js", "content.js"], "run_at": "document_start", "all_frames": true],
            ],
            "background": ["service_worker": "background.js"],
            "action": ["default_title": "광고 차단", "default_popup": "popup.html"],
        ]
    }

    private static var rules: [[String: Any]] {
        // 사용자가 직접 연 페이지(main_frame)는 막지 않는다.
        let types = FilterRules.allTypes.sorted()
        let conditions: [[String: Any]] =
            [["requestDomains": hosts, "domainType": "thirdParty"], ["requestDomains": ownHosts]] + paths.map { ["urlFilter": $0] }
        return conditions.enumerated().map { index, condition in
            [
                "id": index + 1, "priority": 1, "action": ["type": "block"],
                "condition": condition.merging(["resourceTypes": types]) { a, _ in a },
            ]
        }
    }

    /// `a.b.c`면 `a.b.c`, `b.c`, `c`. 하위 도메인까지 포함해 견줄 때 쓴다.
    private static let hostScript = "const withParents = host => host.split('.').map((_, i, all) => all.slice(i).join('.'));"

    /// 끈 사이트에서는 숨긴 칸을 다시 보인다. AD_OFF는 만들 때 정하는 이름이다. 프레임 안에서는 바깥 페이지의 사이트를 따른다.
    private static let content = """
        (() => {
          const above = location.ancestorOrigins, top = above && above.length ? above[above.length - 1] : location.origin;
          let host = '';
          try { host = new URL(top).hostname; } catch {}
          // 개발 중인 화면이나 공유기 설정에는 광고가 없고, 이름이 비슷한 칸만 잘못 숨긴다.
          if (/^(localhost|\\[::1\\]|.+\\.local|(127|10)(\\.\\d+){3}|192\\.168(\\.\\d+){2}|172\\.(1[6-9]|2\\d|3[01])(\\.\\d+){2})$/.test(host)) {
            document.documentElement.setAttribute('AD_OFF', '');
            return;
          }
          chrome.storage.local.get({ off: [] }).then(({ off }) => {
            if (withParents(host).some(h => off.includes(h))) document.documentElement.setAttribute('AD_OFF', '');
            else chrome.runtime.sendMessage({ hide: location.hostname });
          });
        })();
        """

    /// 사이트마다 다른 광고 칸은 그 사이트를 열 때만 숨긴다. 모두 넣으면 모든 페이지가 느려진다.
    private static let background = """
        importScripts('hosts.js');
        const sites = fetch(chrome.runtime.getURL('sites.json')).then(r => r.json());
        chrome.runtime.onMessage.addListener((message, sender) => {
          if (!message.hide || !sender.tab) return;
          sites.then(all => {
            const hosts = withParents(message.hide), isIn = list => hosts.some(h => list.includes(h));
            if (isIn(all.withoutHiding)) return;
            const pick = map => hosts.flatMap(h => Object.hasOwn(map, h) ? map[h] : []);
            const shown = new Set(pick(all.exceptions));
            const common = shown.size && !isIn(all.withoutCommon) ? all.disputed : [];
            const found = [...common, ...pick(all.bySite)].filter(s => !shown.has(s));
            if (!found.length) return;
            const css = found.map(s => (s.includes(',') ? all.hidingGroup : all.hiding).replace('SELECTOR', () => s)).join('\\n');
            chrome.scripting.insertCSS({ target: { tabId: sender.tab.id, frameIds: [sender.frameId] }, css, origin: 'USER' });
          });
        });
        """

    private static let popup = """
        <!doctype html><html lang="ko"><meta charset="utf-8">
        <style>
          :root { color-scheme: light dark; font: 13px -apple-system; }
          body { width: 240px; margin: 14px; } h1 { font-size: 14px; margin: 0 0 4px; } p { margin: 0 0 12px; opacity: .7; overflow-wrap: anywhere; }
          button { font: inherit; width: 100%; padding: 6px; }
        </style>
        <h1 id="state">광고 차단</h1><p id="host"></p><button id="toggle" hidden></button>
        <script src="hosts.js"></script><script src="popup.js"></script></html>
        """

    private static let popupScript = """
        const $ = id => document.getElementById(id);
        (async () => {
          const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
          let host = '';
          try { const url = new URL(tab.url); if (url.protocol.startsWith('http')) host = url.hostname.replace(/^www\\./, ''); } catch {}
          if (!host) { $('host').textContent = '이 페이지에서는 쓰지 않습니다.'; return; }
          const covers = h => withParents(host).includes(h);
          let { off } = await chrome.storage.local.get({ off: [] });
          const draw = () => {
            const isOff = off.some(covers);
            $('state').textContent = isOff ? '광고 차단 꺼짐' : '광고 차단 중';
            $('host').textContent = host;
            $('toggle').textContent = isOff ? '이 사이트에서 켜기' : '이 사이트에서 끄기';
            $('toggle').hidden = false;
          };
          draw();
          $('toggle').onclick = async () => {
            off = off.some(covers) ? off.filter(h => !covers(h)) : [...off, host];
            const allow = { id: 1, priority: 100, action: { type: 'allowAllRequests' }, condition: { requestDomains: off, resourceTypes: ['main_frame'] } };
            await chrome.declarativeNetRequest.updateDynamicRules({ removeRuleIds: [1], addRules: off.length ? [allow] : [] });
            await chrome.storage.local.set({ off });
            draw();
            chrome.tabs.reload(tab.id);
          };
        })();
        """
}
