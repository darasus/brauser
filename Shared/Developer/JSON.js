// Developer Mode: shows a JSON answer as a tree that folds. Reads the text itself instead of
// using JSON.parse, so long numbers and repeated keys appear exactly as they were sent.
(() => {
  if (window.top !== window || !/^(application|text)\/(json|[\w.+-]+\+json)$/i.test(document.contentType)) return;
  const source = document.body && document.body.innerText;
  if (!source || source.length > 8e6) return;

  let at = 0;
  const fail = () => { throw new SyntaxError('at ' + at); };
  const space = () => { while (at < source.length && ' \t\n\r'.includes(source[at])) at++; };
  const string = () => {
    const start = at++;
    while (at < source.length && source[at] !== '"') at += source[at] === '\\' ? 2 : 1;
    if (source[at++] !== '"') fail();
    return JSON.parse(source.slice(start, at));
  };
  const value = (depth) => {
    if (depth > 400) fail();
    space();
    const c = source[at];
    if (c === '"') return { kind: 'string', text: string() };
    if (c === '{' || c === '[') {
      const isObject = c === '{', end = isObject ? '}' : ']', items = [];
      at++; space();
      if (source[at] === end) { at++; return { kind: isObject ? 'object' : 'array', items }; }
      for (;;) {
        let key = items.length;
        if (isObject) { space(); if (source[at] !== '"') fail(); key = string(); space(); if (source[at++] !== ':') fail(); }
        items.push([key, value(depth + 1)]);
        space();
        const next = source[at++];
        if (next === end) return { kind: isObject ? 'object' : 'array', items };
        if (next !== ',') fail();
      }
    }
    const word = /^(?:true|false|null|-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)/.exec(source.slice(at, at + 400));
    if (!word) fail();
    at += word[0].length;
    return { kind: /^[tf]/.test(word[0]) ? 'boolean' : word[0] === 'null' ? 'null' : 'number', text: word[0] };
  };

  let root;
  try { root = value(0); space(); if (at < source.length) fail(); } catch { return; }

  const sheet = new CSSStyleSheet();
  sheet.replaceSync(`
    :root{color-scheme:light dark}
    body{margin:0;padding:18px 22px 110px;font:13px/1.65 ui-monospace,Menlo,monospace;background:light-dark(#fff,#1b1b1f);color:light-dark(#24242a,#e6e6ea)}
    .bar{position:sticky;top:0;display:flex;gap:6px;padding:6px 0 12px;background:inherit;font:12px system-ui}
    .bar button{font:inherit;font-weight:500;border:0;border-radius:99px;padding:5px 12px;background:light-dark(#0000000f,#ffffff1c);color:inherit}
    .bar button:hover{background:light-dark(#0000001c,#ffffff2e)}
    details,.row{padding-left:18px;position:relative} details.root{padding-left:0}
    summary{list-style:none;cursor:default;margin-left:-18px;padding-left:18px;border-radius:6px} details.root>summary{margin-left:0}
    summary::-webkit-details-marker{display:none}
    summary::before{content:"";position:absolute;left:4px;margin-top:7px;border:4px solid transparent;border-left:6px solid light-dark(#0006,#fff7);transform-origin:3px 4px;transition:transform .12s}
    details.root>summary::before{left:4px} details[open]>summary::before{transform:rotate(90deg)}
    summary:hover,.row:hover{background:light-dark(#0000000a,#ffffff0f)}
    .key{color:light-dark(#7a3e9d,#c8a6ff)} .string{color:light-dark(#1a7f4b,#8fd9a8);overflow-wrap:anywhere;white-space:pre-wrap} .number{color:light-dark(#0b62c4,#7cb8ff)}
    .boolean,.null{color:light-dark(#c2410c,#ffab70)} .note{color:light-dark(#0007,#fff8)} a{color:inherit}
    pre{margin:0;white-space:pre-wrap;overflow-wrap:anywhere}
    @media (prefers-reduced-motion:reduce){summary::before{transition:none}}`);

  const make = (tag, name, text) => { const el = document.createElement(tag); if (name) el.className = name; if (text !== undefined) el.textContent = text; return el; };
  const label = (key, isIndex) => { const el = make('span', isIndex ? 'note' : 'key', String(key)); return [el, document.createTextNode(': ')]; };
  const leaf = (node) => {
    const el = make('span', node.kind, node.kind === 'string' ? JSON.stringify(node.text) : node.text);
    if (node.kind === 'string' && /^https?:\/\/\S+$/.test(node.text)) {
      const a = make('a', '', el.textContent); a.href = node.text; el.replaceChildren(a);
    }
    return el;
  };
  const STEP = 200;
  const fill = (into, node, depth, from = 0) => {
    for (const [key, child] of node.items.slice(from, from + STEP)) into.append(line(key, child, depth + 1, node.kind === 'array'));
    const left = node.items.length - from - STEP;
    if (left > 0) {
      const more = make('div', 'row'), button = make('button', '', `Show ${Math.min(left, STEP)} more of ${left}`);
      button.onclick = () => { more.remove(); fill(into, node, depth, from + STEP); };
      more.append(button); into.append(more);
    }
  };
  const line = (key, node, depth, isIndex) => {
    const isBranch = node.items && node.items.length;
    const el = make(isBranch ? 'details' : 'div', isBranch ? (depth ? '' : 'root') : 'row');
    const head = isBranch ? make('summary') : el;
    if (key !== null) head.append(...label(key, isIndex));
    if (!node.items) head.append(leaf(node));
    else {
      const [open, end] = node.kind === 'object' ? ['{', '}'] : ['[', ']'];
      const count = node.items.length;
      head.append(`${open} `, make('span', 'note', count ? `${count} ${node.kind === 'object' ? (count === 1 ? 'key' : 'keys') : (count === 1 ? 'item' : 'items')} ` : ''), end);
    }
    if (isBranch) {
      el.append(head);
      // Built when it is first opened, so a big answer shows at once.
      let filled = false;
      const open = () => { if (!filled) { filled = true; fill(el, node, depth); } };
      el.addEventListener('toggle', () => { if (el.open) open(); });
      el.expand = open;
      if (depth < 2 && node.items.length <= STEP) { open(); el.open = true; }
    }
    return el;
  };

  const tree = make('div'), raw = make('pre', '', source);
  tree.append(line(null, root, 0, false));
  raw.hidden = true;
  const bar = make('div', 'bar');
  const button = (text, action) => { const el = make('button', '', text); el.onclick = action; bar.append(el); return el; };
  const swap = button('Raw', () => { raw.hidden = !raw.hidden; tree.hidden = !raw.hidden; swap.textContent = raw.hidden ? 'Raw' : 'Tree'; });
  button('Expand All', () => {
    let left = 5000;
    const visit = (el) => { if (left-- > 0) { el.expand && el.expand(); el.open = true; for (const child of el.children) if (child.tagName === 'DETAILS') visit(child); } };
    for (const el of tree.children) if (el.tagName === 'DETAILS') visit(el);
  });
  button('Collapse All', () => { for (const el of tree.querySelectorAll('details')) if (!el.classList.contains('root')) el.open = false; });
  document.adoptedStyleSheets = [sheet];
  document.body.replaceChildren(bar, tree, raw);
  document.body.dataset.brauserJson = 'tree';
})();
