// Brauser's password autofill. Runs in Brauser's own content world, so the page can't
// see or call it. It tells Brauser when a sign-in field gets focus (and where it is, for
// the suggestions menu), fills what Brauser sends back, and reports sign-ins so Brauser
// can offer to save the password.
(() => {
  if (window.__brauserPasswords) return;
  const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.brauserPasswords;
  if (!handler) return;
  const post = (message) => { try { handler.postMessage(message); } catch (_) {} };

  // Fields that were password fields at some point: "show password" buttons turn them into text.
  const passwordFields = new WeakSet();
  // Names this one document, so what was picked for it can't end up in the page that replaced it.
  const documentID = Array.from(crypto.getRandomValues(new Uint32Array(4)), (n) => n.toString(36)).join('');
  let active = null;      // the sign-in field the menu is for
  let activeKind = null;
  let menuOpen = false;
  let menuHasSelection = false;

  const isInput = (el) => el instanceof HTMLInputElement;
  const shown = (el) => {
    const r = el.getBoundingClientRect();
    if (r.width < 2 || r.height < 2) return false;
    const st = getComputedStyle(el);
    return st.visibility !== 'hidden' && st.display !== 'none' && parseFloat(st.opacity || '1') > 0.05;
  };
  const usable = (el) => isInput(el) && !el.disabled && !el.readOnly && el.type !== 'hidden' && shown(el);
  const isPassword = (el) => isInput(el) && (el.type === 'password' || passwordFields.has(el));
  const hint = (el) => [el.name, el.id, el.getAttribute('placeholder'), el.getAttribute('aria-label'), el.autocomplete]
    .filter(Boolean).join(' ').toLowerCase();
  const notLogin = /search|query|zoek|suche|recherche|coupon|promo|captcha|otp|one-time|verification|code/;
  const isUserish = (el) => isInput(el) && ['text', 'email', 'tel'].includes(el.type) && !isPassword(el) &&
    !notLogin.test(hint(el)) && !/one-time-code/.test(el.autocomplete || '');
  const userWords = /user|e-?mail|login|account|identifier|phone|benutzer|gebruiker|utilisateur|signin|sign-in/;

  const scopeOf = (el) => (el && (el.form || (el.closest && el.closest('form')))) || document;
  const inputsIn = (root) => Array.from(root.querySelectorAll('input')).filter(usable);
  const passwordsIn = (root) => inputsIn(root).filter(isPassword);

  const usernameFor = (root, password) => {
    const inputs = inputsIn(root);
    const tagged = inputs.find((i) => /\b(username|email)\b/.test(i.autocomplete || '') && !isPassword(i));
    if (tagged) return tagged;
    const end = password ? inputs.indexOf(password) : inputs.length;
    for (let k = end - 1; k >= 0; k--) if (isUserish(inputs[k])) return inputs[k];
    return null;
  };

  const looksLikeSignUp = (root, el) => {
    if (/new-password/.test(el.autocomplete || '')) return true;
    if (/current-password/.test(el.autocomplete || '')) return false;
    const passwords = passwordsIn(root);
    if (passwords.length >= 2) return true;
    const words = [root.id, root.getAttribute && root.getAttribute('action'), root.className, location.pathname]
      .filter((v) => typeof v === 'string').join(' ').toLowerCase();
    return /sign-?up|register|registr|create|join|aanmeld|neues?|new-account/.test(words) && !/log-?in|sign-?in/.test(words);
  };

  /// What kind of sign-in field `el` is, or null.
  const kindOf = (el) => {
    if (!usable(el)) return null;
    const root = scopeOf(el);
    if (isPassword(el)) return looksLikeSignUp(root, el) ? 'newPassword' : 'password';
    if (!isUserish(el)) return null;
    if (/\b(username|webauthn)\b/.test(el.autocomplete || '')) return 'username';
    if (passwordsIn(root).length > 0) return usernameFor(root, passwordsIn(root)[0]) === el ? 'username' : null;
    // The first step of a two-step sign-in: one account field and not much else.
    const others = inputsIn(root).filter((i) => ['text', 'email', 'tel'].includes(i.type));
    return others.length <= 2 && userWords.test(hint(el) + ' ' + el.type) ? 'username' : null;
  };

  // Where a field is on screen. A page that is zoomed in (iOS zooms to a field that gets
  // focus; a pinch does the same anywhere) shows only part of itself, larger: the visual
  // viewport says which part and how much larger.
  const rectOf = (el) => {
    const r = el.getBoundingClientRect();
    const vv = window.visualViewport;
    const scale = vv ? vv.scale : 1, left = vv ? vv.offsetLeft : 0, top = vv ? vv.offsetTop : 0;
    return { x: (r.left - left) * scale, y: (r.top - top) * scale, w: r.width * scale, h: r.height * scale };
  };

  const report = (el) => {
    const kind = kindOf(el);
    if (!kind) { if (active) dismiss(); return; }
    active = el;
    activeKind = kind;
    if (isPassword(el)) passwordFields.add(el);
    post({ type: 'focus', kind, document: documentID, rect: rectOf(el), viewport: { w: innerWidth, h: innerHeight } });
  };

  const dismiss = () => {
    active = null;
    activeKind = null;
    menuOpen = false;
    post({ type: 'dismiss' });
  };

  document.addEventListener('focusin', (e) => report(e.target), true);
  // Clicking a field that already has focus shows the menu again.
  document.addEventListener('pointerdown', (e) => {
    const el = e.target;
    if (isInput(el) && el === document.activeElement && kindOf(el)) { setTimeout(() => report(el), 0); return; }
    if (active && !(isInput(el) && kindOf(el))) dismiss();
  }, true);

  let moving = false;
  const follow = () => {
    if (!active || moving) return;
    moving = true;
    requestAnimationFrame(() => {
      moving = false;
      if (!active) return;
      if (!active.isConnected || !shown(active)) { dismiss(); return; }
      post({ type: 'move', rect: rectOf(active), viewport: { w: innerWidth, h: innerHeight } });
    });
  };
  addEventListener('scroll', follow, true);
  addEventListener('resize', follow, true);
  if (window.visualViewport) {
    window.visualViewport.addEventListener('resize', follow);
    window.visualViewport.addEventListener('scroll', follow);
  }

  document.addEventListener('keydown', (e) => {
    if (!active || e.target !== active || !menuOpen) return;
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp' || e.key === 'Escape' || (e.key === 'Enter' && menuHasSelection)) {
      e.preventDefault();
      e.stopImmediatePropagation();
      post({ type: 'key', key: e.key });
    } else if (e.key === 'Tab') {
      dismiss();
    }
  }, true);
  // Typing in the field narrows nothing yet; it just keeps the menu where it is.
  document.addEventListener('input', (e) => {
    if (isPassword(e.target)) passwordFields.add(e.target);
  }, true);

  // MARK: Filling

  const setValue = (el, text) => {
    el.focus();
    const setter = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(el), 'value')?.set;
    setter ? setter.call(el, text) : (el.value = text);
    el.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertReplacementText', data: text }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
  };

  const fill = (username, password, forDocument) => {
    if (forDocument !== documentID) return false;
    const el = active && active.isConnected ? active : document.activeElement;
    const root = scopeOf(el);
    const passwords = passwordsIn(root);
    let filled = false;
    if (username != null && username !== '') {
      const field = isUserish(el) && kindOf(el) === 'username' ? el : usernameFor(root, passwords[0] || null);
      if (field) { setValue(field, username); filled = true; }
    }
    if (password != null && password !== '') {
      let targets;
      if (activeKind === 'newPassword') {
        // New password and its confirmation, not the "current password" field.
        targets = passwords.filter((p) => !/current-password/.test(p.autocomplete || ''));
        if (passwords.length === 3 && targets.length === 3) targets = passwords.slice(1);
      } else {
        targets = isPassword(el) ? [el] : passwords.slice(0, 1);
      }
      for (const p of targets) { passwordFields.add(p); setValue(p, password); filled = true; }
    }
    if (filled) {
      const last = isPassword(el) ? el : (passwords[0] || el);
      if (last && last.focus) last.focus();
    }
    dismiss();
    return filled;
  };

  // MARK: Noticing sign-ins

  let lastSent = '';
  let lastSentAt = 0;
  const submitWords = /log ?in|sign ?in|sign ?up|continue|next|submit|register|create|join|save|update|change|anmelden|einloggen|weiter|inloggen|aanmelden|volgende|connexion|suivant|entrar|acceder|accedi|войти|далее/i;

  const capture = (root) => {
    const filledPasswords = passwordsIn(root).filter((p) => p.value);
    if (filledPasswords.length === 0) {
      // First step of a two-step sign-in: remember the account for the password step.
      const field = root === document ? null : usernameFor(root, null);
      const kind = field && kindOf(field);
      if (field && field.value && kind === 'username') post({ type: 'username', username: field.value.trim() });
      return;
    }
    let password;
    if (filledPasswords.length >= 2) {
      const current = filledPasswords.find((p) => /current-password/.test(p.autocomplete || ''));
      const fresh = filledPasswords.filter((p) => p !== current);
      password = fresh[fresh.length - 1].value;
    } else {
      password = filledPasswords[0].value;
    }
    const field = usernameFor(root, filledPasswords[0]);
    let username = field && field.value ? field.value.trim() : '';
    if (!username) {
      const hidden = root.querySelector('input[autocomplete~="username"], input[type="hidden"][name*="user" i], input[type="hidden"][name*="email" i]');
      if (hidden && hidden.value) username = hidden.value.trim();
    }
    const key = username + '\n' + password;
    if (key === lastSent && Date.now() - lastSentAt < 3000) return;
    lastSent = key;
    lastSentAt = Date.now();
    post({ type: 'submit', username, password });
  };

  document.addEventListener('submit', (e) => capture(e.target instanceof HTMLFormElement ? e.target : scopeOf(e.target)), true);
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' && isInput(e.target) && !(menuOpen && menuHasSelection)) capture(scopeOf(e.target));
  }, true);
  document.addEventListener('click', (e) => {
    const button = e.target.closest && e.target.closest('button, input[type=submit], input[type=button], [role=button], a');
    if (!button) return;
    const root = scopeOf(button);
    const isSubmit = (button.type === 'submit' && button.form) ||
      submitWords.test((button.innerText || button.value || button.getAttribute('aria-label') || '').trim().slice(0, 40));
    if (isSubmit) capture(root);
  }, true);

  window.__brauserPasswords = {
    fill,
    setMenu(open, hasSelection) { menuOpen = open; menuHasSelection = hasSelection; },
    // For checks: where the fields are and what kind they are.
    probe() {
      return inputsIn(document).map((i) => ({ kind: kindOf(i), type: i.type, name: i.name, value: i.value }));
    },
  };
})();
