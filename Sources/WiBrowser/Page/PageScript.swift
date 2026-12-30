/// 모든 프레임의 격리된 월드에서 도는 스크립트. 페이지의 코드는 이 스크립트를 볼 수 없다.
/// 읽기와 위치 계산만 한다. 클릭과 입력은 여기서 하지 않는다.
enum PageScript {
    static let source = #"""
(() => {
  if (globalThis.__wi) return;
  const W = globalThis.__wi = {};
  W.token = [...crypto.getRandomValues(new Uint8Array(8))].map(b => b.toString(16).padStart(2, '0')).join('');

  // --- 요소 번호 ---
  let next = 1;
  const numbers = new WeakMap(), elements = new Map();
  const numberOf = el => {
    let n = numbers.get(el);
    if (!n) { n = next++; numbers.set(el, n); elements.set(n, new WeakRef(el)); }
    return n;
  };
  const elementOf = n => { const el = elements.get(n)?.deref(); return el?.isConnected ? el : null; };

  // --- DOM 도우미 ---
  const parentOf = n => n.assignedSlot || n.parentNode || (n instanceof ShadowRoot ? n.host : null);
  const childrenOf = el => {
    if (el.shadowRoot) return el.shadowRoot.childNodes;
    if (el.localName === 'slot') { const a = el.assignedNodes(); if (a.length) return a; }
    return el.childNodes;
  };
  const contains = (outer, node) => { for (let n = node; n; n = parentOf(n)) if (n === outer) return true; return false; };
  const deepElementAt = (x, y) => {
    let el = document.elementFromPoint(x, y);
    while (el?.shadowRoot) { const inner = el.shadowRoot.elementFromPoint(x, y); if (!inner || inner === el) break; el = inner; }
    return el;
  };
  const activeElement = () => { let el = document.activeElement; while (el?.shadowRoot?.activeElement) el = el.shadowRoot.activeElement; return el; };
  const inView = el => { const r = el.getBoundingClientRect(); return r.bottom > 0 && r.top < innerHeight && r.right > 0 && r.left < innerWidth; };
  const squash = s => (s || '').replace(/\s+/g, ' ').trim();
  const cut = (s, n) => s.length > n ? s.slice(0, n) + '…' : s;

  // --- 프레임 ---
  // window.parent[i]의 비교는 다른 도메인 사이에서도 허용된다. 메시지를 주고받지 않아 페이지가 속일 수 없다.
  W.path = () => {
    const path = [];
    for (let w = window; w !== w.parent; w = w.parent) {
      let i = 0;
      while (i < w.parent.length && w.parent[i] !== w) i++;
      if (i === w.parent.length) return null;
      path.unshift(i);
    }
    return path;
  };
  const frameIndex = el => { for (let i = 0; i < window.length; i++) if (window[i] === el.contentWindow) return i; return -1; };
  const frameElement = i => [...document.querySelectorAll('iframe,frame')].find(el => el.contentWindow === window[i]);

  // 자식 프레임 좌표를 이 프레임 좌표로 바꾼다. 화면 밖이면 스크롤하고, 가려졌으면 알린다.
  W.throughFrame = (i, x, y) => {
    const el = frameElement(i);
    if (!el) return { error: 'stale_ref' };
    const place = () => {
      const r = el.getBoundingClientRect(), s = getComputedStyle(el);
      return { x: r.left + el.clientLeft + parseFloat(s.paddingLeft) + x, y: r.top + el.clientTop + parseFloat(s.paddingTop) + y };
    };
    let p = place();
    if (p.x < 0 || p.y < 0 || p.x >= innerWidth || p.y >= innerHeight) {
      scrollBy({ left: p.x < 0 || p.x >= innerWidth ? p.x - innerWidth / 2 : 0, top: p.y < 0 || p.y >= innerHeight ? p.y - innerHeight / 2 : 0, behavior: 'instant' });
      p = place();
    }
    const hit = deepElementAt(p.x, p.y);
    return hit === el ? p : { error: 'covered', by: describe(hit) };
  };

  // --- 역할과 이름 ---
  const ROLES = { button: '버튼', link: '링크', textbox: '입력', searchbox: '입력', combobox: '선택', listbox: '선택', checkbox: '체크', radio: '라디오',
    switch: '스위치', tab: '탭', menuitem: '메뉴', menuitemcheckbox: '메뉴', menuitemradio: '메뉴', option: '항목', slider: '조절', treeitem: '항목' };
  const INPUTS = { checkbox: '체크', radio: '라디오', button: '버튼', submit: '버튼', reset: '버튼', image: '버튼', file: '파일', range: '조절' };
  const roleOf = (el, style, parentPointer) => {
    const tag = el.localName;
    if (tag === 'input') return el.type === 'hidden' ? null : INPUTS[el.type] || '입력';
    if (tag === 'textarea') return '입력';
    if (tag === 'select') return '선택';
    if (el.isContentEditable && !el.parentElement?.isContentEditable) return '편집';
    const role = ROLES[el.getAttribute('role')];
    if (role) return role;
    if (tag === 'button' || tag === 'summary') return '버튼';
    if (tag === 'a' && el.hasAttribute('href')) return '링크';
    if (tag !== 'label' && (el.hasAttribute('onclick') || (style.cursor === 'pointer' && !parentPointer))) return '클릭';
    return null;
  };
  const secret = el => el.localName === 'input' && (el.type === 'password' || /password|one-time-code|cc-/.test(el.autocomplete || ''));
  const visibleText = el => {
    let s = '';
    const visit = n => {
      if (n.nodeType === 3) { s += n.data; return; }
      if (n.nodeType !== 1 || /^(script|style|noscript|template)$/.test(n.localName)) return;
      if (n.localName === 'img') { s += ' ' + (n.alt || '') + ' '; return; }
      if (n.localName === 'svg') { s += ' ' + (n.getAttribute('aria-label') || n.querySelector('title')?.textContent || '') + ' '; return; }
      const d = getComputedStyle(n);
      if (d.display === 'none' || d.visibility === 'hidden') return;
      if (d.display !== 'inline') s += ' ';
      for (const c of childrenOf(n)) { if (s.length > 400) return; visit(c); }
      if (d.display !== 'inline') s += ' ';
    };
    for (const c of childrenOf(el)) visit(c);
    return squash(s);
  };
  const isField = el => /^(input|textarea|select)$/.test(el.localName);
  const nameOf = el => {
    const by = (el.getAttribute('aria-labelledby') || '').split(/\s+/).filter(Boolean).map(id => el.getRootNode().getElementById?.(id)?.textContent || '').join(' ');
    const label = isField(el) ? [...(el.labels || [])].map(l => [...l.childNodes].filter(n => n !== el && !(n.nodeType === 1 && isField(n))).map(n => n.textContent).join(' ')).join(' ') : '';
    const button = el.localName === 'input' && INPUTS[el.type] === '버튼' ? el.value || el.alt || (el.type === 'submit' ? '제출' : '') : '';
    const own = isField(el) || el.isContentEditable ? '' : visibleText(el);
    return cut(squash(by) || squash(el.getAttribute('aria-label')) || squash(label) || squash(button) || own || squash(el.getAttribute('placeholder')) || squash(el.title) || squash(el.getAttribute('name')), 120);
  };
  const stateOf = el => {
    const s = [];
    if (el.localName === 'select') s.push(`= "${cut(squash(el.selectedOptions[0]?.label), 60)}" (${cut([...el.options].slice(0, 12).map(o => squash(o.label)).join(', '), 200)}${el.options.length > 12 ? ', …' : ''})`);
    else if (secret(el)) s.push('(값 숨김)');
    else if (/^(textarea|input)$/.test(el.localName) && !INPUTS[el.type]) s.push(`= "${cut(squash(el.value), 200)}"`);
    else if (el.isContentEditable) s.push(`= "${cut(squash(el.innerText), 200)}"`);
    const checked = el.checked ?? (el.getAttribute('aria-checked') === 'true');
    if (checked) s.push('(선택됨)');
    if (el.getAttribute('aria-selected') === 'true') s.push('(현재)');
    const open = el.getAttribute('aria-expanded');
    if (open) s.push(open === 'true' ? '(펼침)' : '(접힘)');
    if (el.disabled || el.getAttribute('aria-disabled') === 'true') s.push('(사용 불가)');
    return s.join(' ');
  };
  const describe = el => {
    for (let n = el; n && n !== document.body; n = parentOf(n)) {
      if (n.nodeType !== 1) continue;
      const role = roleOf(n, getComputedStyle(n), false);
      if (role) return { n: numberOf(n), role, name: nameOf(n) };
    }
    return el ? { role: el.localName, name: cut(visibleText(el), 60) } : { role: '없음', name: '' };
  };

  // --- 읽기 ---
  W.snapshot = rootNumber => {
    const out = [];
    let text = '', textInView = false;
    const flush = () => {
      const s = squash(text);
      if (s && !/^[#|\s-]+$/.test(s)) out.push({ k: 't', s, v: textInView });
      text = ''; textInView = false;
    };
    const visit = (node, muted, pointer) => {
      if (node.nodeType === 3) {
        if (!muted && node.data.trim()) { text += node.data; textInView ||= !!node.parentElement && inView(node.parentElement); }
        else if (!muted) text += ' ';
        return;
      }
      if (node.nodeType !== 1 || /^(script|style|noscript|template|head|svg|option)$/.test(node.localName)) return;
      const style = getComputedStyle(node);
      // 숨긴 파일 칸도 라벨이 보이면 사람이 쓸 수 있다.
      if (node.type === 'file' && node.localName === 'input' && (style.display === 'none' || style.visibility !== 'visible') && [...node.labels].some(l => l.getClientRects().length && getComputedStyle(l).visibility === 'visible')) {
        flush(); out.push({ k: 'e', n: numberOf(node), r: INPUTS.file, s: nameOf(node), x: stateOf(node), v: [...node.labels].some(inView) });
        return;
      }
      if (style.display === 'none' || node.getAttribute('aria-hidden') === 'true') return;
      const hidden = style.visibility !== 'visible';
      if (/^i?frame$/.test(node.localName)) {
        const r = node.getBoundingClientRect(), i = frameIndex(node);
        if (!hidden && i >= 0 && r.width > 20 && r.height > 20) { flush(); out.push({ k: 'f', i, v: inView(node) }); }
        return;
      }
      if (node.localName === 'img') { if (!muted && !hidden && node.alt) text += ` [그림: ${cut(squash(node.alt), 80)}] `; return; }
      const block = !/^(inline|contents|table-cell)/.test(style.display) || node.localName === 'br';
      const role = hidden ? null : roleOf(node, style, pointer);
      const box = role && node.getBoundingClientRect();
      if (role && (box.width > 0 && box.height > 0 || INPUTS[node.type])) {
        const name = nameOf(node), state = stateOf(node);
        if (name || state || role !== '클릭') { flush(); out.push({ k: 'e', n: numberOf(node), r: role, s: name, x: state, v: inView(node) }); muted = true; }
        if (isField(node) || node.isContentEditable) return;
      } else if (block) flush();
      if (/^h[1-6]$/.test(node.localName) && !muted) text += '#'.repeat(+node.localName[1]) + ' ';
      else if (node.localName === 'li' && !muted) text += '- ';
      for (const c of childrenOf(node)) visit(c, muted || hidden && c.nodeType === 3, pointer || style.cursor === 'pointer');
      if (style.display === 'table-cell' && !muted) text += ' | ';
      if (block && !muted) flush();
    };
    const root = rootNumber ? elementOf(rootNumber) : document.body;
    if (rootNumber && !root) return { token: W.token, path: W.path(), error: 'stale_ref' };
    if (root) visit(root, false, false);
    flush();
    return { token: W.token, path: W.path(), items: out };
  };

  // --- 누를 위치 찾기 ---
  W.locate = n => {
    const el = elementOf(n);
    if (!el) return { error: 'stale_ref' };
    // 라벨을 누르면 칸이 눌린다. 라벨 안의 링크나 다른 버튼 위는 피한다.
    const reaches = hit => contains(el, hit) || hit.closest?.('label')?.control === el && [el, null].includes(hit.closest('a[href],button,input,select,textarea,summary'));
    const spot = on => {
      const rects = [...on.getClientRects()].filter(r => r.width > 1 && r.height > 1);
      let by = null, seen = false;
      for (const r of rects) {
        const l = Math.max(r.left, 0), t = Math.max(r.top, 0), w = Math.min(r.right, innerWidth) - l, h = Math.min(r.bottom, innerHeight) - t;
        if (w <= 1 || h <= 1) continue;
        seen = true;
        for (const [fx, fy] of [[.5, .5], [.25, .5], [.75, .5], [.5, .25], [.5, .75], [.1, .5], [.9, .5]]) {
          const x = l + w * fx, y = t + h * fy, hit = deepElementAt(x, y);
          if (hit && reaches(hit)) return { x, y };
          by ||= hit;
        }
      }
      return seen ? { error: 'covered', by: describe(by) } : { error: rects.length ? 'offscreen' : 'not_visible' };
    };
    const reach = on => {
      const p = spot(on);
      if (p.error !== 'offscreen' && p.error !== 'covered') return p;
      on.scrollIntoView({ block: 'center', inline: 'nearest', behavior: 'instant' });
      return spot(on);
    };
    let p = reach(el), on = el;
    // 칸은 숨기고 라벨만 보이는 페이지가 많다. 사람처럼 라벨을 누른다.
    if (p.error && p.error !== 'covered') for (const label of el.labels || []) {
      const q = reach(label);
      if (!q.error) { p = q; on = label; break; }
    }
    return { ...p, tag: el.localName, type: el.type || '', checked: !!el.checked, readonly: !!el.readOnly, secret: secret(el), disabled: !!el.disabled, editable: el.isContentEditable || /^(input|textarea)$/.test(el.localName) && !INPUTS[el.type], name: nameOf(el), box: boxOf(on) };
  };
  const boxOf = el => { const r = el.getBoundingClientRect(); return { x: r.left, y: r.top, width: r.width, height: r.height }; };

  // --- 무엇을 누르는지 ---
  // 폼 안의 칸 이름이 폼의 속성을 가릴 수 있어(name="method") 원래 함수를 직접 부른다.
  const attr = (el, n) => Element.prototype.getAttribute.call(el, n) || '';
  const isMultiline = el => el.localName === 'textarea' || el.isContentEditable;
  const isEditable = el => el.isContentEditable || /^(input|textarea)$/.test(el.localName) && !INPUTS[el.type] && el.type !== 'hidden';
  const editables = root => [...root.querySelectorAll('input,textarea,select,[contenteditable]')].filter(e => (e.localName === 'select' || isEditable(e)) && e.getClientRects().length);
  const isSearch = (field, form, all) => {
    if (all.some(e => secret(e) || e !== field && isMultiline(e))) return false;
    if (form && (attr(form, 'role') === 'search' || /search|query/i.test(attr(form, 'action')))) return true;
    if (!field) return false;
    if (field.type === 'search' || Element.prototype.closest.call(field, '[role=search],search')) return true;
    return [nameOf(field), attr(field, 'name'), attr(field, 'id'), attr(field, 'placeholder')].some(s => /검색|찾기|search|query|keyword/i.test(s) || /^(q|s|wd)$/.test(s));
  };
  // 누를 수 없는 자리의 이름. 여러 내용을 담은 큰 상자는 그 자리의 이름이라고 볼 수 없다.
  const ownLabel = hit => {
    if (!hit || hit === document.body || hit === document.documentElement) return '';
    const s = squash(attr(hit, 'aria-label')) || visibleText(hit);
    return s.length > 60 ? '' : s;
  };
  // 놓으면 지워지는 자리인지. 휴지통은 그림뿐일 때가 많아 바깥 상자의 id와 class까지 본다.
  const isTrash = hit => {
    const label = ownLabel(hit);
    if (/휴지통|쓰레기통|🗑|\b(trash|recycle)\b/iu.test(label)) return true;
    // 삭제 버튼이 달린 카드나 행은 휴지통이 아니다. 버튼의 글을 빼고 남은 글을 본다.
    let near = label;
    for (const b of hit?.querySelectorAll?.('button,a[href],[role=button]') || []) near = near.replace(squash(visibleText(b)), () => ' ');
    near = near.trim() || label;
    for (let n = hit, i = 0; n && n !== document.body && i < 4; n = parentOf(n)) {
      if (n.nodeType !== 1) continue;
      i++;
      near += ' ' + ['id', 'class', 'aria-label', 'title', 'data-testid', 'data-action'].map(a => attr(n, a)).join(' ');
    }
    near = near.replace(/([a-z])([A-Z])/g, '$1 $2').replace(/[-_]/g, ' ');
    return /휴지통|쓰레기통|삭제|🗑|\b(trash|trashcan|recycle|delete|remove|discard)\b/iu.test(near);
  };
  // `under`는 그 자리에 겹쳐 있는 요소들. 끄는 동안에는 따라다니는 그림이 휴지통을 가리기도 한다.
  const intentOf = (hit, under = []) => {
    const { el, ...intent } = targetOf(hit);
    return { ...intent, trash: [hit, ...under].some(isTrash), document: W.token, number: el ? numberOf(el) : 0,
      under: under.map(e => targetOf(e).el).filter(Boolean).map(numberOf) };
  };
  const targetOf = hit => {
    let el = null;
    for (let n = hit; n && n !== document.body && !el; n = parentOf(n)) {
      if (n.nodeType !== 1) continue;
      const parent = n.parentElement;
      if (roleOf(n, getComputedStyle(n), !!parent && getComputedStyle(parent).cursor === 'pointer')) el = n;
    }
    el ||= hit?.closest?.('label')?.control;
    if (!el) return { el: hit, tag: hit?.localName || '', type: '', role: '', name: ownLabel(hit), hint: '', href: '', submit: false, editable: false, multiline: false, search: false, form: null, fields: [] };
    const editable = isEditable(el), form = el.form || null, root = el.getRootNode();
    const mine = form ? editables(root).filter(e => e.form === form) : editables(root).filter(inView);
    const field = editable ? el : mine.find(e => e.localName !== 'select');
    const search = isSearch(field, form, form ? mine : []);
    const submit = !!form && (el.localName === 'button' && el.type === 'submit' || el.localName === 'input' && /^(submit|image)$/.test(el.type));
    const main = submit ? el : form && [...root.querySelectorAll('button,input')].find(e => e.form === form && /^(submit|image)$/.test(e.type));
    const post = form && /^post$/i.test(submit && attr(el, 'formmethod') || attr(form, 'method'));
    const name = nameOf(el);
    return {
      el, tag: el.localName, type: el.type || '', role: roleOf(el, getComputedStyle(el), false) || '', name,
      hint: name ? '' : cut(squash([attr(el, 'data-testid'), attr(el, 'data-action'), attr(el, 'id'), attr(el, 'class')].join(' ').replace(/([a-z])([A-Z])/g, '$1 $2').replace(/[-_]/g, ' ')), 200),
      href: el.localName === 'a' && !/^#|^$/.test(attr(el, 'href')) ? el.href : '',
      submit, editable, multiline: editable && isMultiline(el), search: editable && search,
      form: form && { post: !!post, search, long: mine.some(isMultiline), label: main ? nameOf(main) : '' },
      fields: mine.filter(e => !secret(e)).map(e => [nameOf(e), squash(e.localName === 'select' ? e.selectedOptions[0]?.label : e.isContentEditable ? e.innerText : e.value)]).filter(p => p[1]).slice(0, 5).map(p => `${cut(p[0], 30)}: ${cut(p[1], 120)}`),
    };
  };
  W.focus = () => {
    const el = activeElement();
    if (el && /^i?frame$/.test(el.localName)) return { frame: frameIndex(el), x: 0, y: 0 };
    return { intent: intentOf(el === document.body ? null : el) };
  };
  // --- 본문 ---
  W.text = () => {
    // 상자가 없는 요소의 innerText는 숨은 글과 스크립트까지 돌려주므로, 상자가 있는 자식만 읽는다.
    const read = e => {
      if (e.nodeType === 3) return e.data;
      if (e.nodeType !== 1) return '';
      if (e.getClientRects().length) return e.innerText ?? '';
      return getComputedStyle(e).display === 'contents' ? [...e.childNodes].map(read).join('\n') : '';
    };
    const longest = s => [...document.querySelectorAll(s)].map(e => read(e).trim()).sort((a, b) => b.length - a.length)[0] || '';
    const body = document.body?.innerText.trim() || '', main = longest('main,[role=main]'), article = longest('article');
    const best = article.length > Math.max(500, main.length * .5) ? article : main.length > Math.max(200, body.length * .2) ? main : body;
    return best.replace(/[ \t\u00a0]+/g, ' ').replace(/ ?\n ?/g, '\n').replace(/\n{3,}/g, '\n\n');
  };

  // --- 드롭다운: 네이티브 메뉴를 띄우면 앱이 멈추므로 유일하게 이벤트를 직접 만든다. ---
  // 항목을 찾기만 한다. 고르기 전에 고를 수 있는지 알려 준다.
  const findOption = (n, wanted) => {
    const el = elementOf(n);
    if (!el) return { error: 'stale_ref' };
    if (el.localName !== 'select') return { error: 'not_select' };
    if (el.disabled) return { error: 'disabled' };
    const all = [...el.options], want = squash(wanted), low = want.toLowerCase();
    const found = all.find(o => squash(o.label) === want) || all.find(o => o.value === wanted) || (low && all.find(o => squash(o.label).toLowerCase().includes(low)));
    if (!found || found.disabled) return { error: 'no_option', options: all.filter(o => !o.disabled).slice(0, 50).map(o => squash(o.label)) };
    return { el, all, found };
  };
  W.hasOption = (n, wanted) => { const { error, options, found } = findOption(n, wanted); return { error, options, selected: !!found?.selected }; };
  W.select = (n, wanted) => {
    const { error, options, el, all, found } = findOption(n, wanted);
    if (error) return { error, options };
    if (el.multiple) for (const o of all) o.selected = o === found; else el.selectedIndex = found.index;
    el.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
    return {};
  };

  // --- 스크롤 ---
  W.scroll = (n, dx, dy) => {
    const page = document.scrollingElement;
    const can = el => { const s = getComputedStyle(el); return dy ? el.scrollHeight > el.clientHeight + 1 && /auto|scroll|overlay/.test(s.overflowY) : el.scrollWidth > el.clientWidth + 1 && /auto|scroll|overlay/.test(s.overflowX); };
    const box = start => { for (let el = start; el; el = parentOf(el)) if (el.nodeType === 1 && el !== page && el !== document.body && can(el)) return el; return null; };
    let target = page;
    if (n) {
      const el = elementOf(n);
      if (!el) return { error: 'stale_ref' };
      target = box(el) || page;
    } else if (dy ? page.scrollHeight <= innerHeight + 1 : page.scrollWidth <= innerWidth + 1) {
      target = box(deepElementAt(innerWidth / 2, innerHeight / 2)) || page;
    }
    const x = target.scrollLeft, y = target.scrollTop;
    target.scrollBy({ left: dx * target.clientWidth, top: dy * target.clientHeight, behavior: 'instant' });
    const at = dy ? target.scrollTop / Math.max(1, target.scrollHeight - target.clientHeight) : target.scrollLeft / Math.max(1, target.scrollWidth - target.clientWidth);
    return { moved: target.scrollLeft !== x || target.scrollTop !== y, percent: Math.round(Math.abs(at) * 100) };
  };

  // --- 좌표 ---
  const origin = el => { const r = el.getBoundingClientRect(), s = getComputedStyle(el); return { x: r.left + el.clientLeft + parseFloat(s.paddingLeft), y: r.top + el.clientTop + parseFloat(s.paddingTop) }; };
  W.frameOrigin = i => { const el = frameElement(i); return el ? origin(el) : { error: 'stale_ref' }; };
  // `dragged`는 끌고 있는 요소. 마우스를 따라다녀도 놓을 곳이 아니므로 뺀다.
  W.at = (x, y, token, dragged) => {
    const moving = token === W.token && dragged ? elementOf(dragged) : null;
    const stack = token ? document.elementsFromPoint(x, y).filter(e => !moving || !contains(moving, e)) : [];
    let el = deepElementAt(x, y);
    if (moving && el && contains(moving, el)) el = stack[0] || null;
    if (el && /^i?frame$/.test(el.localName)) { const o = origin(el); return { frame: frameIndex(el), x: x - o.x, y: y - o.y }; }
    return { intent: intentOf(el, stack.filter(e => !contains(e, el)).slice(0, 8)) };
  };
  W.rect = n => {
    const el = elementOf(n);
    if (!el) return { error: 'stale_ref' };
    if (!inView(el) || el.getBoundingClientRect().bottom > innerHeight) el.scrollIntoView({ block: 'center', inline: 'nearest', behavior: 'instant' });
    const r = el.getBoundingClientRect();
    return { x: r.left, y: r.top, width: r.width, height: r.height };
  };
  W.rectIfVisible = n => { const el = elementOf(n), r = el?.getBoundingClientRect(); return r && r.width && r.height && getComputedStyle(el).visibility === 'visible' ? { x: r.left, y: r.top } : { error: 'gone' }; };
  W.secrets = () => {
    const found = [];
    const visit = root => { for (const el of root.querySelectorAll('*')) { if (secret(el) && inView(el)) { const r = el.getBoundingClientRect(); found.push({ x: r.left, y: r.top, width: r.width, height: r.height }); } if (el.shadowRoot) visit(el.shadowRoot); } };
    visit(document);
    return found;
  };
  // AI의 오른쪽 클릭에는 맥의 메뉴를 열지 않는다. 취소된 사건을 무시하는 페이지가 있어, 페이지가 다 본 뒤에 취소한다.
  // 맨 바깥에서 취소하되, 페이지가 도중에 전달을 끊으면(cancelBubble) 그 자리에서 취소한다.
  let blocksMenu = null, released = false;
  addEventListener('contextmenu', e => {
    if (!blocksMenu || !e.isTrusted) return;
    for (const node of e.composedPath()) node.addEventListener('contextmenu', e => { if (node === window || e.cancelBubble) e.preventDefault(); }, { signal: blocksMenu.signal });
  }, true);
  addEventListener('mouseup', e => { if (e.isTrusted && e.button === 2) released = true; }, true);
  W.blockMenu = on => { blocksMenu?.abort(); blocksMenu = on ? new AbortController() : null; released = false; return true; };
  W.hasReleased = () => released;
  W.hasFocus = n => { const el = elementOf(n), a = activeElement(); return !!el && !!a && contains(el, a); };

  const announce = () => webkit.messageHandlers.wi.postMessage(W.token);
  announce();
  // 뒤로 가서 되살아난 문서는 스크립트를 다시 돌리지 않으므로 직접 알린다.
  addEventListener('pageshow', e => { if (e.isTrusted && e.persisted) announce(); });
})();
"""#
}
