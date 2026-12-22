// Find on page. Runs in Brauser's own content world. Marks matches with the CSS Custom
// Highlight API, so the page's own elements are never touched.
(() => {
  if (window.__brauserFind) return;
  const LIMIT = 2000;
  let matches = [], current = -1, sheet = null;
  const skipped = new Set(['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE', 'TEXTAREA', 'SELECT', 'OPTION', 'IFRAME', 'OBJECT']);

  const style = () => {
    if (sheet && document.adoptedStyleSheets.includes(sheet)) return;
    sheet = new CSSStyleSheet();
    sheet.replaceSync('::highlight(brauser-find){background-color:#ffe680;color:#000}::highlight(brauser-find-now){background-color:#ff9500;color:#000}');
    document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
  };

  // The visible text in reading order. Words may run across elements inside a line; a new
  // block or a line break ends one.
  const read = () => {
    const parts = [];
    let text = '', block = null;
    const seen = new Map();
    const blockOf = (el) => {
      if (seen.has(el)) return seen.get(el);
      let found = null;
      if (!skipped.has(el.tagName) && el.checkVisibility({ checkOpacity: false, checkVisibilityCSS: true })) {
        const display = getComputedStyle(el).display;
        found = display.startsWith('inline') && display !== 'inline-block' && el.parentElement ? blockOf(el.parentElement) : el;
      }
      seen.set(el, found);
      return found;
    };
    const walker = document.createTreeWalker(document.body || document.documentElement, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT);
    while (walker.nextNode()) {
      const node = walker.currentNode;
      if (node.nodeType === 1) { if (node.tagName === 'BR') text += '\n'; continue; }
      if (!node.data || !node.parentElement) continue;
      const home = blockOf(node.parentElement);
      if (!home) continue;
      if (home !== block) { text += '\n'; block = home; }
      parts.push({ node, start: text.length });
      text += node.data;
    }
    return { parts, text };
  };

  // Lower case, without changing how long the text is: places in it have to stay the same.
  const fold = (text) => {
    const lower = text.toLowerCase();
    return (lower.length === text.length ? lower : text).replace(/[\s\u00a0]/g, ' ');
  };

  const paint = () => {
    if (!window.CSS || !CSS.highlights) return;
    style();
    CSS.highlights.set('brauser-find', new Highlight(...matches.filter((_, i) => i !== current)));
    if (current >= 0) {
      const now = new Highlight(matches[current]);
      now.priority = 1;
      CSS.highlights.set('brauser-find-now', now);
    } else CSS.highlights.delete('brauser-find-now');
  };

  const show = () => {
    if (current < 0) return;
    const box = matches[current].getBoundingClientRect();
    // Clear of Brauser's bar at the bottom.
    if (box.top < 40 || box.bottom > innerHeight - 140 || box.left < 0 || box.right > innerWidth) {
      const el = matches[current].startContainer.parentElement;
      el && el.scrollIntoView({ block: 'center', inline: 'nearest' });
      const after = matches[current].getBoundingClientRect();
      if (after.top < 40 || after.bottom > innerHeight - 140) scrollBy(0, after.top - innerHeight / 2);
    }
  };

  const answer = () => ({ count: matches.length, index: current + 1 });

  window.__brauserFind = {
    search(query) {
      const before = current >= 0 ? matches[current].getBoundingClientRect().top : null;
      matches = []; current = -1;
      const needle = fold(query);
      if (needle.trim()) {
        const { parts, text } = read();
        const hay = fold(text);
        let from = 0, part = 0;
        while (matches.length < LIMIT) {
          const at = hay.indexOf(needle, from);
          if (at < 0) break;
          const end = at + needle.length;
          while (part + 1 < parts.length && parts[part + 1].start <= at) part++;
          let last = part;
          while (last + 1 < parts.length && parts[last + 1].start < end) last++;
          const a = parts[part], b = parts[last];
          if (a && at - a.start <= a.node.length && end - b.start <= b.node.length) {
            const range = document.createRange();
            range.setStart(a.node, at - a.start);
            range.setEnd(b.node, end - b.start);
            matches.push(range);
          }
          from = end;
        }
        // Start with what is on screen, or stay where the last search was.
        const top = before === null ? 0 : Math.max(0, before - 4);
        current = matches.findIndex((m) => m.getBoundingClientRect().bottom > top);
        if (current < 0 && matches.length) current = 0;
      }
      paint(); show();
      return answer();
    },
    step(by) {
      if (matches.length) { current = (current + by + matches.length) % matches.length; paint(); show(); }
      return answer();
    },
    clear() {
      matches = []; current = -1;
      if (window.CSS && CSS.highlights) { CSS.highlights.delete('brauser-find'); CSS.highlights.delete('brauser-find-now'); }
      return answer();
    },
  };
})();
