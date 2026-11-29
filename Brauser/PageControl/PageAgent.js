// Brauser page agent. Runs in Brauser's own content world, so the page can't see
// or tamper with it. It finds what you can act on, clicks, types, scrolls and
// draws the numbered labels. Every call from Swift prepends this file, and the
// guard below makes repeat runs free.
(() => {
  if (window.__brauser) return;

  const INTERACTIVE = [
    'a[href]', 'button', 'input:not([type=hidden])', 'textarea', 'select', 'summary', 'label[for]',
    '[role=button]', '[role=link]', '[role=tab]', '[role=menuitem]', '[role=checkbox]', '[role=radio]',
    '[role=switch]', '[role=option]', '[role=searchbox]', '[role=textbox]', '[role=combobox]',
    '[contenteditable=""]', '[contenteditable=true]', '[onclick]', '[tabindex]:not([tabindex="-1"])'
  ].join(',');
  const FIELD = 'input:not([type=hidden]):not([type=button]):not([type=submit]):not([type=checkbox]):not([type=radio]):not([type=image]):not([type=reset]), textarea, [contenteditable=""], [contenteditable=true], [role=searchbox], [role=textbox], [role=combobox]';

  let nextId = 1;
  const byId = new Map();
  let labelMap = new Map();
  let labelHost = null;
  let labelRoot = null;
  let labelsOn = false;

  const idFor = (el) => {
    if (!el.__bid) el.__bid = nextId++;
    byId.set(el.__bid, new WeakRef(el));
    return el.__bid;
  };
  const elFor = (id) => byId.get(id)?.deref() ?? null;

  const isVisible = (el) => {
    const r = el.getBoundingClientRect();
    if (r.width < 2 || r.height < 2) return false;
    const st = getComputedStyle(el);
    return st.visibility !== 'hidden' && st.display !== 'none' && parseFloat(st.opacity) > 0.05;
  };
  const inViewport = (el) => {
    const r = el.getBoundingClientRect();
    return r.bottom > 0 && r.right > 0 && r.top < innerHeight && r.left < innerWidth;
  };

  const clean = (s) => (s || '').replace(/\s+/g, ' ').trim();
  const labelOf = (el) => {
    const aria = el.getAttribute('aria-label');
    if (aria) return clean(aria);
    const by = el.getAttribute('aria-labelledby');
    if (by) {
      const t = by.split(/\s+/).map((i) => document.getElementById(i)?.innerText || '').join(' ');
      if (clean(t)) return clean(t);
    }
    if (el.matches('input, textarea, select')) {
      const lbl = el.labels?.[0]?.innerText;
      const t = el.type;
      if (['submit', 'button', 'reset'].includes(t)) return clean(el.value || lbl || t);
      return clean(lbl || el.placeholder || el.getAttribute('title') || el.name || el.id || t);
    }
    const text = clean(el.innerText);
    if (text) return text.slice(0, 120);
    const img = el.querySelector('img[alt], svg title');
    if (img) return clean(img.getAttribute?.('alt') || img.textContent);
    return clean(el.getAttribute('title') || el.getAttribute('href') || '');
  };
  const roleOf = (el) => {
    const role = el.getAttribute('role');
    if (role) return role;
    if (el.matches(FIELD)) return 'field';
    if (el.tagName === 'A') return 'link';
    if (el.tagName === 'SELECT') return 'select';
    if (el.matches('input[type=checkbox]')) return 'checkbox';
    if (el.matches('input[type=radio]')) return 'radio';
    return 'button';
  };

  const collect = (selector, viewportFirst = true) => {
    const seen = new Set();
    const out = [];
    for (const el of document.querySelectorAll(selector)) {
      if (!isVisible(el)) continue;
      // Skip elements nested inside another interactive element we already have.
      const parent = el.parentElement?.closest(INTERACTIVE);
      if (parent && seen.has(parent) && !el.matches(FIELD)) continue;
      seen.add(el);
      out.push(el);
    }
    if (viewportFirst) {
      out.sort((a, b) => (inViewport(b) - inViewport(a)) ||
        (a.getBoundingClientRect().top - b.getBoundingClientRect().top));
    }
    return out;
  };

  const fold = (s) => clean(s).toLowerCase().normalize('NFD').replace(/\p{M}/gu, '').replace(/[^\p{L}\p{N} ]+/gu, ' ').replace(/\s+/g, ' ').trim();

  const score = (label, query) => {
    const l = fold(label), q = fold(query);
    if (!l || !q) return 0;
    if (l === q) return 1;
    if (l.startsWith(q + ' ') || l.startsWith(q)) return 0.9;
    if (new RegExp('\\b' + q.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '\\b').test(l)) return 0.85;
    if (l.includes(q)) return 0.75;
    if (l.length >= 3 && q.includes(l)) return 0.6;
    const lt = new Set(l.split(' ')), qt = q.split(' ');
    const hit = qt.filter((t) => lt.has(t)).length;
    return hit ? 0.7 * hit / Math.max(qt.length, Math.min(lt.size, 6)) : 0;
  };

  const flash = (el) => {
    const r = el.getBoundingClientRect();
    const box = document.createElement('div');
    Object.assign(box.style, {
      position: 'fixed', left: r.left - 4 + 'px', top: r.top - 4 + 'px', width: r.width + 8 + 'px',
      height: r.height + 8 + 'px', borderRadius: '10px', pointerEvents: 'none', zIndex: 2147483647,
      boxShadow: '0 0 0 2px rgba(255,255,255,.9), 0 0 24px 6px rgba(120,170,255,.75)',
      transition: 'opacity .5s ease', opacity: '1'
    });
    document.documentElement.appendChild(box);
    setTimeout(() => { box.style.opacity = '0'; }, 450);
    setTimeout(() => box.remove(), 1000);
  };

  const scroller = () => {
    const doc = document.scrollingElement || document.documentElement;
    if (doc.scrollHeight > innerHeight + 20) return null; // the window scrolls
    // Apps that scroll an inner container: pick the largest scrollable element.
    let best = null, area = 0;
    for (const el of document.querySelectorAll('body *')) {
      const st = getComputedStyle(el);
      if (!/(auto|scroll)/.test(st.overflowY) || el.scrollHeight <= el.clientHeight + 20) continue;
      const a = el.clientWidth * el.clientHeight;
      if (a > area) { area = a; best = el; }
    }
    return best;
  };

  const setValue = (el, text) => {
    if (el.isContentEditable) {
      el.focus();
      document.execCommand('selectAll', false);
      document.execCommand('insertText', false, text);
      return;
    }
    const proto = Object.getPrototypeOf(el);
    const setter = Object.getOwnPropertyDescriptor(proto, 'value')?.set;
    el.focus();
    setter ? setter.call(el, text) : (el.value = text);
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
  };

  const drawLabels = () => {
    if (!labelsOn) return;
    if (!labelHost) {
      labelHost = document.createElement('div');
      labelRoot = labelHost.attachShadow({ mode: 'closed' });
      Object.assign(labelHost.style, { position: 'fixed', inset: '0', pointerEvents: 'none', zIndex: 2147483647 });
      document.documentElement.appendChild(labelHost);
    }
    const host = labelRoot;
    host.replaceChildren();
    const style = document.createElement('style');
    style.textContent = `.b{position:fixed;font:600 12px/1 -apple-system,system-ui;color:#fff;padding:4px 7px;border-radius:999px;
      background:rgba(20,24,34,.55);backdrop-filter:blur(10px) saturate(1.8);-webkit-backdrop-filter:blur(10px) saturate(1.8);
      box-shadow:inset 0 0 0 .5px rgba(255,255,255,.55),0 2px 10px rgba(0,0,0,.25);transform:translate(-30%,-45%)}`;
    host.appendChild(style);
    labelMap = new Map();
    let n = 1;
    for (const el of collect(INTERACTIVE)) {
      if (!inViewport(el)) continue;
      const r = el.getBoundingClientRect();
      const b = document.createElement('div');
      b.className = 'b';
      b.textContent = n;
      b.style.left = Math.max(2, r.left) + 'px';
      b.style.top = Math.max(2, r.top) + 'px';
      host.appendChild(b);
      labelMap.set(n, idFor(el));
      if (++n > 150) break;
    }
  };
  let raf = 0;
  const redraw = () => { cancelAnimationFrame(raf); raf = requestAnimationFrame(drawLabels); };
  addEventListener('scroll', redraw, { capture: true, passive: true });
  addEventListener('resize', redraw, { passive: true });

  const click = (el) => {
    el.scrollIntoView({ block: 'center', inline: 'nearest' });
    flash(el);
    const a = el.closest('a[href]');
    if (a && a.target && a.target !== '_self') a.target = '_self';
    if (el.matches(FIELD)) { el.focus(); return; }
    el.click();
  };

  window.__brauser = {
    elements(limit = 80, fieldsOnly = false) {
      return collect(fieldsOnly ? FIELD : INTERACTIVE).slice(0, limit).map((el) => ({
        id: idFor(el), label: labelOf(el).slice(0, 80), role: roleOf(el), visible: inViewport(el)
      }));
    },

    match(query, fieldsOnly = false) {
      let best = null, bestScore = 0;
      for (const el of collect(fieldsOnly ? FIELD : INTERACTIVE)) {
        let s = score(labelOf(el), query);
        if (s > 0 && inViewport(el)) s += 0.05;
        if (s > bestScore) { bestScore = s; best = el; }
      }
      return best ? { id: idFor(best), label: labelOf(best).slice(0, 80), role: roleOf(best), score: bestScore } : null;
    },

    defaultField() {
      const active = document.activeElement;
      if (active && active.matches?.(FIELD)) return { id: idFor(active), label: labelOf(active), role: 'field' };
      const fields = collect(FIELD);
      const search = fields.find((f) => f.type === 'search' || f.getAttribute('role') === 'searchbox' ||
        /search|query|zoek|поиск|^q$/i.test((f.name || '') + ' ' + (f.placeholder || '') + ' ' + (f.getAttribute('aria-label') || '')));
      const el = search || fields.find(inViewport) || fields[0];
      return el ? { id: idFor(el), label: labelOf(el), role: 'field' } : null;
    },

    describe(id) {
      const el = elFor(id);
      return el ? { id, label: labelOf(el).slice(0, 80), role: roleOf(el) } : null;
    },

    click(id) {
      const el = elFor(id);
      if (!el) return false;
      click(el);
      return true;
    },

    clickLabel(n) {
      const id = labelMap.get(n);
      if (!id) return null;
      const el = elFor(id);
      if (!el) return null;
      const info = { id, label: labelOf(el).slice(0, 80), role: roleOf(el) };
      click(el);
      return info;
    },

    labelInfo(n) {
      const id = labelMap.get(n);
      const el = id && elFor(id);
      return el ? { id, label: labelOf(el).slice(0, 80), role: roleOf(el) } : null;
    },

    fill(id, text) {
      const el = elFor(id);
      if (!el) return false;
      el.scrollIntoView({ block: 'center' });
      flash(el);
      setValue(el, text);
      return true;
    },

    submit(id) {
      const el = (id && elFor(id)) || document.activeElement;
      if (!el || el === document.body) return false;
      const form = el.form || el.closest?.('form');
      if (form) {
        form.target = '_self';
        form.requestSubmit ? form.requestSubmit() : form.submit();
        return true;
      }
      for (const type of ['keydown', 'keypress', 'keyup']) {
        el.dispatchEvent(new KeyboardEvent(type, { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true }));
      }
      return true;
    },

    scroll(fraction) {
      const target = scroller();
      const top = fraction * innerHeight;
      target ? target.scrollBy({ top, behavior: 'smooth' }) : scrollBy({ top, behavior: 'smooth' });
      return true;
    },

    scrollEdge(bottom) {
      const target = scroller();
      const top = bottom ? (target || document.scrollingElement).scrollHeight : 0;
      target ? target.scrollTo({ top, behavior: 'smooth' }) : scrollTo({ top, behavior: 'smooth' });
      return true;
    },

    find(text) {
      getSelection()?.removeAllRanges();
      const found = window.find(text, false, false, true, false, true, false);
      if (found) {
        const node = getSelection()?.anchorNode?.parentElement;
        node?.scrollIntoView({ block: 'center', behavior: 'smooth' });
        if (node) flash(node);
      }
      return found;
    },

    showLabels() { labelsOn = true; drawLabels(); return labelMap.size; },
    hideLabels() { labelsOn = false; labelHost?.remove(); labelHost = null; labelRoot = null; labelMap = new Map(); return true; },

    zoom(delta) {
      const root = document.documentElement;
      const current = parseFloat(root.style.zoom || '1');
      const next = delta === 0 ? 1 : Math.min(3, Math.max(0.3, current + delta));
      root.style.zoom = String(next);
      return next;
    },

    playPause() {
      const media = [...document.querySelectorAll('video, audio')];
      const playing = media.find((m) => !m.paused && !m.ended);
      if (playing) { playing.pause(); return 'paused'; }
      const target = media.find((m) => isVisible(m) && inViewport(m)) || media[0];
      if (target) { target.play(); return 'playing'; }
      return 'none';
    },

    viewport() {
      return { x: scrollX, y: scrollY, w: innerWidth, h: innerHeight };
    },

    // True when the field (or focused element) is a search box, so submitting it is harmless.
    searchy(id) {
      const el = (id && elFor(id)) || document.activeElement;
      if (!el || el === document.body) return false;
      const hint = [el.type, el.name, el.id, el.placeholder, el.getAttribute?.('aria-label'), el.getAttribute?.('role')].join(' ');
      if (/search|query|zoek|поиск|suche|recherche|buscar|^q$|\bq\b/i.test(hint)) return true;
      const form = el.form || el.closest?.('form');
      if (!form) return false;
      if (form.querySelector('input[type=password], input[autocomplete*=cc-], input[name*=card i]')) return false;
      return form.getAttribute('role') === 'search' || /search|zoek|find/i.test(form.action || '') || (form.method || 'get').toLowerCase() === 'get';
    },

    text(max = 8000) {
      const main = document.querySelector('article, main, [role=main]') || document.body;
      const desc = document.querySelector('meta[name=description]')?.content || '';
      return clean(desc + '\n' + (main?.innerText || '')).slice(0, max);
    }
  };
})();
