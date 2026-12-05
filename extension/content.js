(() => {
  'use strict';
  const U = globalThis.arttText, M = globalThis.arttMessages;
  const hostname = location.hostname;
  // debugOpenOverlay exists for the automated browser tests, which set it through the
  // extension's own storage. A web page cannot change it; in normal use the overlay
  // lives in a closed shadow root that page scripts cannot read or alter.
  let settings = {enabled: true, language: 'pt-BR', dictionary: [], pausedSites: [], theme: 'auto', debugOpenOverlay: false};
  let settingsLoaded = false, composing = false;
  let editor = null, snapshot = null, matches = [], requestId = 0, timer = null;
  // The last result the engine confirmed for this editor.
  let committed = null;
  // Findings kept on screen after a suggestion is applied, until the recheck
  // confirms or replaces them.
  let optimistic = null;
  // '' when idle, 'CHECKING' while a visible check runs, otherwise the error code of the last check.
  let state = '', startingRetries = 0;
  // Findings dismissed with "Ignorar" on this page: rule id plus the flagged words.
  const ignored = new Set();
  // The open card: a finding ('match'), the state of the review ('state'), a notice
  // ('info') or a step of the AI improvement ('ai').
  let card = null, cardKind = null, cardMatch = null, cardRect = null, cardCount = 0;
  let aiRequestId = 0, activeRewriteToken = null;
  let aiStatus = null, aiStatusAt = 0;
  let host = null, shadow = null, overlay = null, badge = null, badgeText = null;
  let renderPending = false, contentDirty = false;
  const editorObserver = new ResizeObserver(requestRender);
  const layoutObserver = new MutationObserver(requestRender);
  const contentObserver = new MutationObserver(() => { contentDirty = true; });
  let observedNodes = [];
  let layoutPoll = null, lastEditorRect = null;
  const DEBOUNCE = 500;
  const BADGES = {
    BACKEND_UNAVAILABLE: 'artt · motor parado',
    ENGINE_STARTING: 'artt · motor iniciando…',
    INVALID_TEXT: 'artt · texto longo demais',
    EXTENSION_RELOADED: 'artt · recarregue a página'
  };
  // After the extension is reloaded or updated, pages opened before keep an
  // orphaned script whose messages throw; that is not an engine failure.
  function sendFailure() {
    let alive = false;
    try { alive = !!chrome.runtime.id; } catch (_) {}
    return {ok:false,error:alive ? 'BACKEND_UNAVAILABLE' : 'EXTENSION_RELOADED'};
  }
  async function ask(message) {
    try { return await chrome.runtime.sendMessage(message); }
    catch (_) { return sendFailure(); }
  }
  function sanitizeSettings() {
    settings.enabled = settings.enabled !== false;
    if (settings.language !== 'pt-PT') settings.language = 'pt-BR';
    settings.dictionary = U.cleanDictionary(settings.dictionary);
    settings.pausedSites = Array.isArray(settings.pausedSites) ? settings.pausedSites.filter(site => typeof site === 'string') : [];
  }
  function allowed() { return settingsLoaded && settings.enabled && !settings.pausedSites.includes(hostname); }
  function ignoreKey(match, text) {
    const from = match.length ? match.offset : Math.max(0, match.offset - 20);
    return (match.rule && match.rule.id || '') + '\n' + text.slice(from, match.offset + match.length);
  }
  function visibleMatches(list, text) {
    const dictionary = new Set(settings.dictionary);
    return list.filter(match => !U.shouldIgnore(match, text, dictionary) && !ignored.has(ignoreKey(match, text)));
  }
  function canEditRich(target, read) {
    return read.supported || U.chatGPTEditorSupport(target, hostname) || U.whatsAppEditorSupport(target, hostname);
  }
  function overlayParent() {
    if (!editor || !editor.isConnected) return document.documentElement;
    let topLayer = null;
    try { topLayer = editor.closest('dialog:modal, :popover-open, :fullscreen'); } catch (_) {}
    if (topLayer) return topLayer;
    const fullscreen = document.fullscreenElement;
    return fullscreen && fullscreen.contains(editor) ? fullscreen : document.documentElement;
  }
  function placeHost() {
    const parent = overlayParent();
    if (host.parentNode !== parent) parent.append(host);
  }
  function viewportBounds() {
    const view = window.visualViewport;
    return view ? {left:Math.max(0,view.offsetLeft),top:Math.max(0,view.offsetTop),right:Math.min(innerWidth,view.offsetLeft+view.width),bottom:Math.min(innerHeight,view.offsetTop+view.height)} : {left:0,top:0,right:innerWidth,bottom:innerHeight};
  }
  function visibleEditorRect() {
    if (!editor.isConnected || editor.checkVisibility && !editor.checkVisibility({checkOpacity:true,checkVisibilityCSS:true})) return null;
    for (let ancestor=host.parentElement; ancestor; ancestor=ancestor.parentElement) {
      const transform=getComputedStyle(ancestor).transform;
      if (transform === 'none') continue;
      const matrix=new DOMMatrixReadOnly(transform);
      if (!matrix.is2D || Math.abs(matrix.b)>0.001 || Math.abs(matrix.c)>0.001) return null;
    }
    const bounds = viewportBounds(), field = editor.getBoundingClientRect();
    const visible = {left:Math.max(field.left,bounds.left),top:Math.max(field.top,bounds.top),right:Math.min(field.right,bounds.right),bottom:Math.min(field.bottom,bounds.bottom)};
    for (let ancestor=editor.parentElement; ancestor; ancestor=ancestor.parentElement) {
      const style=getComputedStyle(ancestor);
      const clipX=/(auto|scroll|hidden|clip)/.test(style.overflowX);
      const clipY=/(auto|scroll|hidden|clip)/.test(style.overflowY);
      if (!clipX && !clipY) continue;
      const rect=ancestor.getBoundingClientRect();
      if (clipX) {visible.left=Math.max(visible.left,rect.left);visible.right=Math.min(visible.right,rect.right);}
      if (clipY) {visible.top=Math.max(visible.top,rect.top);visible.bottom=Math.min(visible.bottom,rect.bottom);}
    }
    if (visible.right-visible.left < 24 || visible.bottom-visible.top < 20) return null;
    return visible;
  }
  function hostCoordinates(x,y) {
    const rect=host.getBoundingClientRect();
    const scaleX=rect.width / host.offsetWidth || 1;
    const scaleY=rect.height / host.offsetHeight || 1;
    return {left:(x-rect.left)/scaleX,top:(y-rect.top)/scaleY,scaleX,scaleY};
  }
  function placeBadge(visible) {
    const bounds=viewportBounds(), geometry=hostCoordinates(0,0);
    const width=badge.offsetWidth*geometry.scaleX, height=badge.offsetHeight*geometry.scaleY, gap=6;
    let left=Math.min(visible.right-width,bounds.right-width-6), top=visible.top-height-gap;
    if (top < bounds.top && bounds.top+height <= visible.top) top=bounds.top;
    if (top < bounds.top) {
      top=visible.top;
      if (visible.right+gap+width <= bounds.right-6) left=visible.right+gap;
      else if (visible.left-gap-width >= bounds.left+6) left=visible.left-gap-width;
      else {
        top=visible.bottom+gap;
        if (top+height > bounds.bottom) return false;
        left=Math.max(bounds.left+6,Math.min(visible.right-width,bounds.right-width-6));
        const points=[left+width/2,left+4,left+width-4];
        if (points.some(x=>document.elementsFromPoint(x,top+height/2).some(element=>element!==host && element.closest('button,input,textarea,select,label,[role="switch"]')))) return false;
      }
    }
    left=Math.max(bounds.left+6,left);
    const position=hostCoordinates(left,top);
    badge.style.left=position.left+'px'; badge.style.top=position.top+'px';
    return true;
  }
  function observeEditor() {
    const nodes=[];
    for (let node=editor;node;node=node.parentElement) nodes.push(node);
    if (nodes.length===observedNodes.length && nodes.every((node,index)=>node===observedNodes[index])) return;
    for (const node of observedNodes) editorObserver.unobserve(node);
    layoutObserver.disconnect();contentObserver.disconnect();observedNodes=nodes;
    for (const node of nodes) {
      editorObserver.observe(node);
      layoutObserver.observe(node,{attributes:true,childList:true,attributeFilter:['class','style','hidden','open','inert','aria-hidden']});
    }
    if (editor.isContentEditable) contentObserver.observe(editor,{subtree:true,childList:true,characterData:true});
    if (!layoutPoll) layoutPoll=setInterval(pollEditor,200);
  }
  // Pages can change a field without an input event (a chat box cleared after sending).
  function changedSilently() {
    if (snapshot.simple) return editor.value !== snapshot.text;
    if (!contentDirty) return false;
    contentDirty = false;
    return U.readEditor(editor).text !== snapshot.text;
  }
  function pollEditor() {
    if (!editor || !editor.isConnected || !allowed()) {requestRender();return;}
    if (snapshot && !composing && changedSilently()) {schedule();return;}
    const rect=editor.getBoundingClientRect();
    if (!lastEditorRect || ['left','top','right','bottom'].some(key=>Math.abs(rect[key]-lastEditorRect[key])>0.5)) requestRender();
  }
  // Only real clicks and key presses count. A page script cannot reach the closed
  // overlay, and an event it fabricates is never trusted.
  function onPress(element, handler) {
    element.addEventListener('click', event => { if (event.isTrusted) handler(event); });
  }
  function addButton(parent, className, label, handler) {
    const button = document.createElement('button'); button.type = 'button'; button.className = className; button.textContent = label;
    onPress(button, handler); parent.append(button);
    return button;
  }
  function actionRow(parent) {
    const row = document.createElement('div'); row.className = 'actions'; parent.append(row);
    return row;
  }
  function appendText(parent, tag, text, className) {
    const el = document.createElement(tag); el.textContent = text; if (className) el.className = className; parent.append(el); return el;
  }
  function applyTheme() {
    if (!host) return;
    if (settings.theme === 'light' || settings.theme === 'dark') host.dataset.theme = settings.theme;
    else delete host.dataset.theme;
  }
  function initUI() {
    if (host) {placeHost();return;}
    host = document.createElement('div');
    host.setAttribute('data-artt-overlay', '');
    host.style.cssText = 'position:fixed;inset:0;z-index:2147483646;pointer-events:none;';
    shadow = host.attachShadow({mode: settings.debugOpenOverlay === true ? 'open' : 'closed'});
    const dark = '--panel:#161614;--ink:#F5F4EC;--muted:#A9A89C;--line:#33332E;--soft:#3A3300;--soft-line:#8A7400;--red:#FF8F86;--underline:#F08A94;--focus:#FFD500;color-scheme:dark;';
    const style = document.createElement('style');
    style.textContent = `
      :host {all:initial; color-scheme:light; font-family:'Archivo','Helvetica Neue',Helvetica,Arial,system-ui,sans-serif;
        --panel:#fff;--ink:#111110;--muted:#66655B;--line:#DEDCD0;--accent:#FFD500;--on-accent:#111110;--soft:#FFF3A6;--soft-line:#E3BE00;--red:#C62F3F;--underline:#DB6675;--focus:#111110;}
      :host([data-theme="dark"]) {${dark}}
      @media (prefers-color-scheme:dark) {:host(:not([data-theme="light"])) {${dark}}}
      * {box-sizing:border-box;}
      #overlay {position:fixed;inset:0;pointer-events:none;overflow:hidden;}
      .line {position:fixed;margin:0;padding:0;border:0;border-bottom:2px solid var(--underline);background:transparent;pointer-events:auto;cursor:pointer;min-height:3px;}
      .line:hover,.line:focus-visible {border-bottom-width:3px;background:color-mix(in srgb,var(--underline) 14%,transparent);}
      .mirror {position:fixed;color:transparent;pointer-events:none;overflow:hidden;background:transparent;}
      .mark {color:transparent;border-bottom:2px solid var(--underline);pointer-events:auto;cursor:pointer;}
      .line.active,.mark.active {border-bottom-width:3px;background:color-mix(in srgb,var(--underline) 24%,transparent);}
      #badge {position:fixed;display:inline-flex;align-items:center;gap:6px;border:1px solid var(--line);border-radius:999px;background:color-mix(in srgb,var(--panel) 88%,transparent);color:var(--muted);backdrop-filter:blur(6px);padding:3px 9px 3px 8px;min-height:24px;font:500 10.5px/1.3 'Archivo','Helvetica Neue',Arial,sans-serif;letter-spacing:.1px;pointer-events:auto;cursor:pointer;box-shadow:none;max-width:240px;opacity:.7;transition:opacity .18s,color .18s,border-color .18s;animation:arttIn .25s ease-out;}
      #badge[hidden] {display:none;}
      #badge .text {min-width:0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;}
      #badge::before {content:"";flex:none;width:5px;height:5px;border-radius:50%;background:var(--accent);}
      #badge:hover,#badge:focus-visible {opacity:1;color:var(--ink);border-color:var(--soft-line);}
      #badge[data-has-matches="true"] {opacity:.95;color:var(--ink);}
      #badge[data-has-matches="true"]::before {background:var(--red);}
      #badge[data-state="error"] {opacity:.95;color:var(--ink);border-color:var(--red);}
      #badge[data-state="error"]::before {content:"!";width:auto;height:auto;border-radius:0;background:none;color:var(--red);font-weight:900;}
      @keyframes arttIn {from {opacity:0;transform:translateY(3px);} to {opacity:.7;transform:none;}}
      @media (prefers-reduced-motion:reduce) {#badge {animation:none;transition:none;}}
      #card {position:fixed;width:300px;max-width:calc(100vw - 20px);max-height:65vh;overflow:auto;padding:14px;border-radius:6px;background:var(--panel);border:1px solid var(--line);border-top:4px solid var(--accent);color:var(--ink);box-shadow:0 12px 34px #0005;pointer-events:auto;font:13px/1.45 'Archivo','Helvetica Neue',Arial,sans-serif;}
      .top {display:flex;align-items:center;justify-content:space-between;margin-bottom:12px;gap:12px;}
      .brand {font-weight:900;font-size:18px;color:var(--ink);letter-spacing:-.7px;}
      .brand::after {content:"";display:inline-block;width:5px;height:5px;margin-left:2px;background:var(--accent);}
      .close {border:0;border-radius:4px;background:transparent;color:var(--muted);cursor:pointer;font-size:20px;line-height:1;min-width:28px;min-height:28px;padding:0;}
      .close:hover {color:var(--ink);}
      .label {font-size:11px;font-weight:700;text-transform:uppercase;letter-spacing:.8px;color:var(--muted);overflow-wrap:anywhere;}
      .message {margin:8px 0 13px;overflow-wrap:anywhere;}
      .suggestions {display:flex;flex-wrap:wrap;gap:7px;margin:10px 0;}
      .actions {display:flex;flex-wrap:wrap;gap:8px;margin-top:10px;}
      .suggest {border:1px solid var(--soft-line);background:var(--soft);color:var(--ink);border-radius:4px;padding:7px 11px;min-height:30px;max-width:100%;cursor:pointer;font:700 13px 'Archivo','Helvetica Neue',Arial,sans-serif;overflow-wrap:anywhere;text-align:left;}
      .suggest:hover {background:var(--accent);color:var(--on-accent);}
      .secondary {border:1.5px solid var(--ink);background:transparent;color:var(--ink);border-radius:4px;padding:6px 9px;min-height:30px;cursor:pointer;font:600 12px 'Archivo','Helvetica Neue',Arial,sans-serif;}
      .secondary:hover:not(:disabled) {background:var(--ink);color:var(--panel);}
      .secondary:disabled {opacity:.5;cursor:default;}
      .note {color:var(--muted);font-size:12px;margin:10px 0 0;overflow-wrap:anywhere;}
      .excerpt {color:var(--red);font-weight:700;overflow-wrap:anywhere;}
      .ai-preview {white-space:pre-wrap;overflow-wrap:anywhere;max-height:110px;overflow:auto;padding:8px;border:1px solid var(--line);border-radius:4px;margin:6px 0 10px;}
      .copy-fallback {width:100%;min-height:50px;margin-top:10px;color:var(--ink);background:var(--panel);border:1px solid var(--line);border-radius:4px;padding:8px;font:inherit;}
      button:focus-visible {outline:3px solid var(--focus);outline-offset:3px;}
    `;
    overlay = document.createElement('div'); overlay.id = 'overlay';
    badge = document.createElement('button'); badge.id = 'badge'; badge.type = 'button'; badge.hidden = true;
    badgeText = document.createElement('span'); badgeText.className = 'text'; badge.append(badgeText);
    onPress(badge, () => {
      if (matches.length) showMatch(matches[0], badge.getBoundingClientRect());
      else showState();
    });
    // Pressing a control of the overlay must not take the caret out of the field being
    // reviewed. Plain text in the card stays selectable.
    shadow.addEventListener('mousedown', event => { if (event.target.closest('button, .mark')) event.preventDefault(); });
    shadow.append(style, overlay, badge);
    applyTheme(); placeHost();
  }
  function clear() {
    requestId++; clearTimeout(timer); timer = null; matches = []; snapshot = null; committed = null; optimistic = null; state = ''; startingRetries = 0;
    for (const node of observedNodes) editorObserver.unobserve(node);
    layoutObserver.disconnect();contentObserver.disconnect();observedNodes=[];contentDirty=false;
    clearInterval(layoutPoll);layoutPoll=null;lastEditorRect=null;
    if (overlay) overlay.replaceChildren();
    if (badge) badge.hidden = true;
    closeCard();
  }
  function closeCard() {
    if (activeRewriteToken) {
      try { chrome.runtime.sendMessage({type:'artt-cancel-rewrite',requestToken:activeRewriteToken}).catch(()=>{}); } catch (_) {}
    }
    activeRewriteToken = null; aiRequestId++;
    const highlighted = cardMatch !== null;
    if (card) card.remove();
    card = null; cardKind = null; cardMatch = null; cardRect = null;
    if (highlighted) requestRender();
  }
  function newCard(kind, rect) {
    initUI(); closeCard();
    card = document.createElement('section'); card.id = 'card'; card.setAttribute('role','dialog'); card.setAttribute('aria-label','Revisão artt');
    cardKind = kind; cardRect = rect || null;
    const top = document.createElement('div'); top.className = 'top';
    const brand = document.createElement('span'); brand.className = 'brand'; brand.textContent = 'artt';
    top.append(brand);
    addButton(top, 'close', '×', closeCard).setAttribute('aria-label','Fechar');
    card.append(top); shadow.append(card);
    // The caller fills the card right after this; place it once its height is known.
    queueMicrotask(positionCard);
    return card;
  }
  // Below the reviewed words when it fits, otherwise above them, so the card does not cover the text.
  function positionCard() {
    if (!card) return;
    const anchor = cardRect || badge.getBoundingClientRect(), bounds = viewportBounds(), geometry = hostCoordinates(0,0);
    const margin = 10, gap = 8;
    const width = Math.min(300*geometry.scaleX, bounds.right-bounds.left-2*margin);
    card.style.width = width/geometry.scaleX+'px'; card.style.maxHeight = '';
    const natural = card.offsetHeight*geometry.scaleY;
    const below = bounds.bottom-margin-(anchor.bottom+gap), above = anchor.top-gap-(bounds.top+margin);
    const onTop = natural > below && above > below;
    const available = Math.max(40, Math.min((bounds.bottom-bounds.top)*.65, onTop ? above : below));
    const height = Math.min(natural, available);
    const top = Math.max(bounds.top+margin, Math.min(onTop ? anchor.top-gap-height : anchor.bottom+gap, bounds.bottom-margin-height));
    const left = Math.max(bounds.left+margin, Math.min(anchor.left, bounds.right-width-margin));
    const local = hostCoordinates(left, top);
    card.style.left = local.left+'px'; card.style.top = local.top+'px';
    card.style.maxHeight = available/local.scaleY+'px';
  }
  function showInfo(message, kind = 'info') {
    const panel = newCard(kind, cardRect);
    appendText(panel,'div','PORTUGUÊS • MOTOR LOCAL','label');
    appendText(panel,'p',message,'message');
    addAIButton(panel);
    if (state === 'BACKEND_UNAVAILABLE') appendText(panel,'p','A extensão só conversa com o motor no seu computador (127.0.0.1:8081).','note');
  }
  function showState() {
    showInfo(state === 'CHECKING' ? 'Revisando o texto…' : state ? M.checkError(state) : 'Texto revisado: nenhuma sugestão.', 'state');
  }
  // A card that describes the state of the review follows it.
  function syncStateCard() {
    if (cardKind !== 'state') return;
    if (matches.length) closeCard(); else showState();
  }
  function stale() { return !editor || !editor.isConnected || !snapshot || U.readEditor(editor).text !== snapshot.text; }
  async function addDictionary(match) {
    if (stale()) { schedule(); showInfo('O texto mudou. Aguarde a nova revisão.'); return; }
    const text = snapshot.text, word = U.normalizeWord(text.slice(match.offset, match.offset + match.length));
    const stored = await chrome.storage.local.get('dictionary');
    const dictionary = U.cleanDictionary([...(Array.isArray(stored.dictionary) ? stored.dictionary : []), word]);
    if (!dictionary.includes(word)) { showInfo('Esta palavra não pôde ser adicionada: o dicionário aceita palavras únicas de até 60 letras, no máximo 5.000.'); return; }
    await chrome.storage.local.set({dictionary});
    settings.dictionary = dictionary;
    if (stale() || snapshot.text !== text) return;
    matches = visibleMatches(matches, text);
    closeCard(); render();
  }
  function ignoreMatch(match) {
    if (stale()) { schedule(); return; }
    ignored.add(ignoreKey(match, snapshot.text));
    matches = visibleMatches(matches, snapshot.text);
    closeCard(); render();
  }
  async function copySuggestion(value, button) {
    try { await navigator.clipboard.writeText(value); button.textContent = 'Copiado'; }
    catch (_) {
      if (!card) return;
      const text = document.createElement('textarea'); text.value = value; text.readOnly = true; text.className = 'copy-fallback';
      card.append(text); text.focus(); text.select();
      appendText(card, 'p', 'Use Ctrl+C ou ⌘C para copiar este trecho.', 'note');
      positionCard();
    }
  }
  // Replaces the value of an input or textarea the way a user edit would: a cancellable
  // beforeinput, the native setter (so that frameworks notice) and then input.
  function replacePlainField(target, expected, value, caret, data) {
    const beforeInput = new InputEvent('beforeinput', {bubbles:true,cancelable:true,inputType:'insertReplacementText',data});
    if (!target.dispatchEvent(beforeInput)) return 'BLOCKED';
    target.focus();
    if (U.readEditor(target).text !== expected) return 'CHANGED';
    const prototype = target.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    Object.getOwnPropertyDescriptor(prototype,'value').set.call(target,value);
    target.setSelectionRange(caret,caret);
    target.dispatchEvent(new InputEvent('input',{bubbles:true,inputType:'insertReplacementText',data}));
    return '';
  }
  async function replaceInRichEditor(target, expected, offset, length, replacement) {
    if (!target.isConnected || U.readEditor(target).text !== expected) return false;
    const desired = U.replaceChecked(expected, expected, offset, length, replacement);
    if (desired === null) return false;
    if (desired === expected) return true;
    target.focus();
    const current = U.readEditor(target);
    if (!target.isConnected || current.text !== expected || !canEditRich(target, current)) return false;
    const range = U.rangeFor(current, offset, length, document);
    if (!range) return false;
    const selection = document.getSelection();
    selection.removeAllRanges(); selection.addRange(range);
    // Native editing sends trusted input events to model editors and keeps undo
    // history. Avoid assigning HTML/textContent or manufacturing input events.
    if (!document.execCommand(replacement === '' ? 'delete' : 'insertText', false, replacement)) return false;
    if (U.readEditor(target).text !== desired) return false;
    // Model editors can reconcile their DOM after the native edit; check the
    // rendered result again before claiming that the edit was retained.
    await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
    return target.isConnected && U.readEditor(target).text === desired;
  }
  // How the optional AI is set up, asked again after a few seconds so a change made
  // with Configurar-IA-API.command shows up without reloading the page.
  async function getAIStatus() {
    if (aiStatus && Date.now() - aiStatusAt < 10000) return aiStatus;
    const answer = await ask({type:'artt-ai-status',automatic:true});
    aiStatus = answer && typeof answer === 'object' ? answer : {ok:false,error:'BACKEND_UNAVAILABLE'};
    aiStatusAt = Date.now();
    return aiStatus;
  }
  function addAIButton(panel) {
    if (!snapshot || !editor || stale() || !snapshot.text.trim()) return;
    const improve = addButton(actionRow(panel), 'secondary', 'Melhorar com IA', () => startRewrite(improve));
    const note = appendText(panel, 'p', '', 'note'); note.hidden = true;
    getAIStatus().then(status => {
      if (!improve.isConnected || !status.ok || !status.remote || !status.host) return;
      improve.textContent = 'Melhorar com IA ↗';
      note.textContent = `IA por API: o texto do campo vai para ${status.host}, só depois de você confirmar.`;
      note.hidden = false; positionCard();
    });
  }
  async function startRewrite(button) {
    if (stale()) { schedule(); showInfo('O texto mudou. Aguarde a nova revisão e tente de novo.'); return; }
    if (snapshot.text.length > 4000) { showInfo('A IA aceita até 4.000 caracteres. Use um texto menor.'); return; }
    button.disabled = true;
    const original = snapshot.text, target = editor, ownAI = aiRequestId;
    aiStatusAt = 0;
    const status = await getAIStatus();
    if (ownAI !== aiRequestId || target !== editor || stale() || snapshot.text !== original) return;
    if (!status.ok) { showInfo(M.aiError(status.error)); return; }
    if (status.starting) { showInfo(M.aiError('ENGINE_STARTING')); return; }
    if (!status.configured) { showInfo(M.aiError(status.keyMissing ? 'AI_KEY_MISSING' : 'AI_NOT_CONFIGURED')); return; }
    if (status.remote) confirmRemote(status.host); else requestRewrite(null);
  }
  // Nothing goes to an API service before this card is answered, every time.
  function confirmRemote(remoteHost) {
    const size = snapshot.text.length.toLocaleString('pt-BR');
    const panel = newCard('ai', cardRect);
    appendText(panel,'div','IA por API','label');
    appendText(panel,'p',`Enviar este texto para ${remoteHost}?`,'message');
    appendText(panel,'p',`O campo inteiro (${size} caracteres) sai do seu computador e vai para o serviço de IA que você configurou. Nada mais é enviado.`,'note');
    const row = actionRow(panel);
    addButton(row,'suggest',`Enviar para ${remoteHost}`,() => requestRewrite(remoteHost));
    addButton(row,'secondary','Cancelar',closeCard);
  }
  async function requestRewrite(remoteHost) {
    if (stale()) { schedule(); showInfo('O texto mudou. Aguarde a nova revisão e tente de novo.'); return; }
    const original = snapshot.text, target = editor, language = settings.language;
    const waiting = newCard('ai', cardRect), ownAI = aiRequestId;
    appendText(waiting,'div',remoteHost ? 'IA por API' : 'IA local','label');
    appendText(waiting,'p',remoteHost ? `Consultando ${remoteHost}…` : 'Consultando a IA local… A primeira resposta pode levar alguns segundos.','message');
    addButton(actionRow(waiting),'secondary','Cancelar',closeCard);
    const requestToken = M.newToken(); activeRewriteToken = requestToken;
    const message = {type:'artt-rewrite',text:original,language,automatic:true,requestToken};
    if (remoteHost) { message.remote = true; message.remoteHost = remoteHost; }
    const result = await ask(message);
    // Closing the card, leaving the field or editing the text discards the answer.
    if (ownAI !== aiRequestId || target !== editor || !target.isConnected || !allowed() || U.readEditor(target).text !== original) return;
    activeRewriteToken = null;
    if (result && result.error === 'REMOTE_CONSENT_REQUIRED' && result.host) { aiStatusAt = 0; confirmRemote(result.host); return; }
    if (!result || !result.ok) { showInfo(M.aiError(result && result.error, remoteHost)); return; }
    if (typeof result.text !== 'string' || !result.text.trim() || result.text.length > 4000) { showInfo(M.aiError('INVALID_RESPONSE')); return; }
    if (result.unchanged || result.text === original) { showInfo(M.NOTHING_TO_IMPROVE); return; }
    showRewrite(target, original, result.text, result.remote === true);
  }
  function showRewrite(target, original, suggestion, remote) {
    const preview = newCard('ai', cardRect), ownAI = aiRequestId;
    appendText(preview,'div',remote ? 'SUGESTÃO DA IA POR API' : 'SUGESTÃO DA IA LOCAL','label');
    appendText(preview,'div','Original','label');
    appendText(preview,'div',original,'ai-preview');
    appendText(preview,'div','Sugestão','label');
    appendText(preview,'div',suggestion,'ai-preview');
    const read = U.readEditor(target), row = actionRow(preview);
    // In a rich editor only the ChatGPT composer takes a whole-text replacement.
    if (read.simple || (U.chatGPTEditorSupport(target, hostname) && U.rangeFor(read, 0, original.length, document))) {
      addButton(row,'suggest','Aplicar no campo',async () => {
        if (ownAI !== aiRequestId || target !== editor || U.readEditor(target).text !== original) { schedule(); showInfo('O texto mudou. Peça uma nova sugestão.'); return; }
        if (read.simple) {
          if (replacePlainField(target, original, suggestion, suggestion.length, suggestion)) { showInfo('Este campo não permitiu a alteração.'); return; }
        } else if (!await replaceInRichEditor(target, original, 0, original.length, suggestion)) {
          if (target === editor && target.isConnected && allowed()) showInfo('O editor não aceitou a alteração. Revise o texto e tente novamente.');
          return;
        }
        if (target !== editor || !target.isConnected || !allowed()) return;
        closeCard(); schedule();
      });
    } else {
      const copy = addButton(row,'suggest','Copiar sugestão',() => copySuggestion(suggestion, copy));
      appendText(preview,'p','Este editor usa formatação. Cole a sugestão após conferir o resultado.','note');
    }
    addButton(row,'secondary','Descartar',closeCard);
  }
  function showMatch(match, rect) {
    if (stale()) { schedule(); return; }
    const panel = newCard('match', rect);
    cardMatch = match; cardCount = matches.length;
    if (matches.length > 1) {
      const navigation = document.createElement('div'); navigation.className = 'top'; panel.append(navigation);
      const index = matches.indexOf(match);
      addButton(navigation,'secondary','←',() => showMatch(matches[(index - 1 + matches.length) % matches.length],rect)).setAttribute('aria-label','Sugestão anterior');
      appendText(navigation,'span',`${index + 1} / ${matches.length}`,'note').style.margin = '0';
      addButton(navigation,'secondary','→',() => showMatch(matches[(index + 1) % matches.length],rect)).setAttribute('aria-label','Próxima sugestão');
    }
    appendText(panel,'div',U.issueLabel(match).toLocaleUpperCase('pt-BR'),'label');
    appendText(panel,'div',snapshot.text.slice(match.offset,match.offset+match.length) || 'Ponto de inserção','excerpt');
    appendText(panel,'p',match.message,'message');
    const safeRange = snapshot.simple || (canEditRich(editor, snapshot) && U.rangeFor(snapshot, match.offset, match.length, document));
    const suggestions = document.createElement('div'); suggestions.className = 'suggestions'; panel.append(suggestions);
    for (const replacement of match.replacements) {
      if (!safeRange && replacement.value === '') {
        appendText(suggestions,'p','Remova o trecho destacado manualmente.','note');
        continue;
      }
      const button = addButton(suggestions,'suggest',(safeRange ? '' : 'Copiar: ') + (replacement.value || '(remover)'),
        () => safeRange ? applyMatch(match, replacement.value) : copySuggestion(replacement.value, button));
    }
    if (!match.replacements.length) appendText(panel,'p','Sem substituição automática. Revise o trecho manualmente.','note');
    if (!safeRange) appendText(panel,'p','Este editor usa formatação ou um modelo próprio. Copie a sugestão e aplique no editor.','note');
    const row = actionRow(panel);
    if (match.rule.issueType === 'misspelling') addButton(row,'secondary','Adicionar ao meu dicionário',() => addDictionary(match));
    addButton(row,'secondary','Ignorar',() => ignoreMatch(match));
    addAIButton(panel);
    requestRender();
  }
  async function applyMatch(match, replacement) {
    if (stale()) { schedule(); showInfo('O texto mudou. Aguarde a nova revisão antes de aplicar.'); return; }
    const target = editor;
    const before = snapshot.text;
    const after = U.replaceChecked(before, before, match.offset, match.length, replacement);
    if (after === null) return;
    // Set before editing: the editor's own input event already triggers schedule().
    const kept = {editor:target,language:settings.language,text:after,matches:U.matchesAfterEdit(matches,match,replacement)};
    optimistic = kept;
    const abandon = () => { if (optimistic === kept) optimistic = null; };
    if (snapshot.simple) {
      const failure = replacePlainField(target, before, after, match.offset + replacement.length, replacement);
      if (failure) {
        abandon();
        if (failure === 'CHANGED') { schedule(); showInfo('O texto mudou. Aguarde a nova revisão antes de aplicar.'); }
        else showInfo('Este campo não permitiu a alteração. Aplique a sugestão manualmente.');
        return;
      }
    } else {
      const done = canEditRich(target, snapshot) && await replaceInRichEditor(target, before, match.offset, match.length, replacement);
      if (!done) {
        abandon();
        if (target !== editor || !target.isConnected || !allowed()) return;
        schedule(); showInfo('Este editor não aceitou a substituição. Revise o texto e tente novamente.'); return;
      }
    }
    if (target !== editor || !target.isConnected || !allowed()) return;
    closeCard(); schedule();
  }
  function render() {
    if (!allowed() || !editor || !editor.isConnected) {clear();return;}
    if (!snapshot) {if (badge)badge.hidden=true;return;}
    initUI(); overlay.replaceChildren();
    observeEditor();
    const rect = editor.getBoundingClientRect();
    lastEditorRect=rect;
    const visible = visibleEditorRect();
    badge.hidden = !visible;
    if (!visible) {closeCard();return;}
    const failed = state && state !== 'CHECKING';
    badgeText.textContent = state === 'CHECKING' ? 'artt · revisando…' : failed ? (BADGES[state] || 'artt · verificar motor') : (matches.length ? `artt · ${matches.length} sugest${matches.length === 1 ? 'ão' : 'ões'}` : 'artt · texto revisado');
    badge.dataset.hasMatches = String(matches.length > 0);
    badge.dataset.state = failed ? 'error' : state ? 'busy' : matches.length ? 'matches' : 'ok';
    badge.hidden=!placeBadge(visible);
    badge.title = failed ? M.checkError(state) : 'Abrir sugestões de português';
    if (!matches.length || stale()) return;
    if (!snapshot.simple) {
      for (const match of matches) {
        if (match.length === 0) continue;
        const range = U.rangeFor(snapshot,match.offset,match.length,document);
        if (!range) continue;
        for (const lineRect of range.getClientRects()) {
          const clipped={left:Math.max(lineRect.left,visible.left),top:Math.max(lineRect.top,visible.top),right:Math.min(lineRect.right,visible.right),bottom:Math.min(lineRect.bottom,visible.bottom)};
          if (clipped.right-clipped.left < 1 || clipped.bottom-clipped.top < 1) continue;
          const line = document.createElement('button'); line.type = 'button'; line.className = match === cardMatch ? 'line active' : 'line'; line.tabIndex = -1;
          line.title = match.message; line.setAttribute('aria-label','Revisar: '+snapshot.text.slice(match.offset,match.offset+match.length));
          const local=hostCoordinates(clipped.left,clipped.top);
          line.style.left=local.left+'px';line.style.top=local.top+'px';line.style.width=(clipped.right-clipped.left)/local.scaleX+'px';line.style.height=(clipped.bottom-clipped.top)/local.scaleY+'px';
          onPress(line, () => showMatch(match,lineRect)); overlay.append(line);
        }
      }
      return;
    }
    const computed = getComputedStyle(editor);
    const mirror = document.createElement('div'); mirror.className = 'mirror';
    for (const property of ['fontFamily','fontSize','fontWeight','fontStyle','lineHeight','letterSpacing','textAlign','textIndent','textTransform','wordSpacing','paddingTop','paddingRight','paddingBottom','paddingLeft','borderTopWidth','borderRightWidth','borderBottomWidth','borderLeftWidth','boxSizing','direction']) mirror.style[property] = computed[property];
    mirror.style.borderStyle = 'solid'; mirror.style.borderColor = 'transparent';
    const local=hostCoordinates(rect.left,rect.top);
    mirror.style.left=local.left+'px';mirror.style.top=local.top+'px';
    mirror.style.width=rect.width/local.scaleX+'px';mirror.style.height=rect.height/local.scaleY+'px';
    mirror.style.clipPath=`inset(${(visible.top-rect.top)/local.scaleY}px ${(rect.right-visible.right)/local.scaleX}px ${(rect.bottom-visible.bottom)/local.scaleY}px ${(visible.left-rect.left)/local.scaleX}px)`;
    mirror.style.whiteSpace=editor.tagName === 'TEXTAREA' ? 'pre-wrap' : 'pre'; mirror.style.overflowWrap=editor.tagName === 'TEXTAREA' ? 'break-word' : 'normal';
    const inner = document.createElement('div');
    inner.style.transform=`translate(${-editor.scrollLeft}px, ${-editor.scrollTop}px)`;
    let cursor=0;
    // Overlapping grammar matches remain available in the review card; the first owns the underline.
    for (const match of [...matches].sort((a,b)=>a.offset-b.offset)) {
      if (match.length === 0) continue;
      if (match.offset < cursor) continue;
      inner.append(document.createTextNode(snapshot.text.slice(cursor,match.offset)));
      const span=document.createElement('span'); span.className=match === cardMatch ? 'mark active' : 'mark'; span.textContent=snapshot.text.slice(match.offset,match.offset+match.length); span.title=match.message;
      onPress(span, () => showMatch(match,span.getBoundingClientRect())); inner.append(span); cursor=match.offset+match.length;
    }
    inner.append(document.createTextNode(snapshot.text.slice(cursor))); mirror.append(inner); overlay.append(mirror);
  }
  function requestRender() {
    if (renderPending) return; renderPending=true;
    requestAnimationFrame(()=>{renderPending=false;render();});
  }
  async function runCheck() {
    timer = null;
    if (!allowed() || !editor || !editor.isConnected || !U.isEligible(editor)) { clear(); return; }
    const target = editor, current = U.readEditor(target), ownId = ++requestId, language = settings.language;
    const baseline = committed && committed.editor === target && committed.language === language ? committed : null;
    const carried = baseline ? U.carryOver(baseline.text,current.text,baseline.matches) : null;
    snapshot = current;
    const shown = pendingMatches(current.text, carried);
    matches = shown.list;
    refreshCard();
    if (!current.text.trim()) { state=''; closeCard(); if(overlay)overlay.replaceChildren(); if(badge)badge.hidden=true; return; }
    if (current.text.length > 20000) { matches=[]; state='INVALID_TEXT'; refreshCard(); syncStateCard(); render(); return; }
    if (carried && carried.unchanged) { state=''; syncStateCard(); render(); return; }
    state=shown.quiet ? '' : 'CHECKING'; syncStateCard(); render();
    // The whole text goes to the engine every time, so the answer is the same as a first review.
    const result = await ask({type:'artt-check',text:current.text,language,automatic:true});
    if (ownId !== requestId || editor !== target || !allowed() || U.readEditor(target).text !== current.text) return;
    if (result && result.error === 'PAUSED') { clear(); return; }
    if (!result || !result.ok) {
      optimistic = null;
      state = result && typeof result.error === 'string' ? result.error : 'SERVER_ERROR';
      // The engine answers "starting" for a few seconds after login; try again without waiting for a key press.
      if (state === 'ENGINE_STARTING' && startingRetries++ < 40) timer = setTimeout(runCheck, 2000);
      syncStateCard(); render(); return;
    }
    startingRetries = 0;
    committed={editor:target,language,text:current.text,matches:result.matches};
    optimistic=null;
    const confirmed=visibleMatches(result.matches,current.text);
    // Same findings as already shown: keep the objects so an open card stays valid.
    if (JSON.stringify(confirmed)!==JSON.stringify(matches)) { matches=confirmed; refreshCard(); }
    state=''; syncStateCard(); render();
  }
  // What to show while a check is pending. Right after an applied suggestion the rest of
  // the last scan stays visible (quiet); otherwise only what the edit left intact.
  function pendingMatches(text, carried) {
    let list = carried ? carried.matches : [], quiet = false;
    // Back at the confirmed text (the edit was undone, say): the confirmed result stands.
    if (carried && carried.unchanged) optimistic = null;
    else if (optimistic && optimistic.editor===editor && optimistic.language===settings.language) {
      quiet = optimistic.text===text;
      list = quiet ? optimistic.matches : U.carryOver(optimistic.text,text,optimistic.matches).matches;
    } else optimistic = null;
    return {list:visibleMatches(list,text),quiet};
  }
  // Keeps the card of a finding in step with the list: same finding, new position or count.
  function refreshCard() {
    if (!card || cardKind !== 'match') return;
    const again=matches.find(m=>U.sameMatch(m,cardMatch));
    if (!again) closeCard();
    else if (again !== cardMatch || matches.length !== cardCount) showMatch(again,cardRect);
  }
  function schedule() {
    requestId++; clearTimeout(timer); timer = null; closeCard();
    if (editor && committed && committed.editor===editor && committed.language===settings.language) {
      snapshot=U.readEditor(editor);
      const carried=U.carryOver(committed.text,snapshot.text,committed.matches);
      const shown=pendingMatches(snapshot.text,carried);
      matches=shown.list;
      state=carried.unchanged || shown.quiet ? '' : 'CHECKING';
      render();
    } else { matches=[]; snapshot=null; if(overlay)overlay.replaceChildren(); if(badge)badge.hidden=true; }
    if(allowed() && editor && !composing)timer=setTimeout(runCheck,DEBOUNCE);
  }
  document.addEventListener('focusin', event => {
    if (event.target === host) return;
    U.rememberPasswordFields(document);
    const target=U.editorRoot(event.target);
    if (!U.isEligible(target)) { editor=null; clear(); if(host)placeHost(); return; }
    // Back in the same unchanged field (after a click on the card, say): keep what is open.
    if (editor===target && snapshot && (!state || state==='CHECKING') && !stale()) { if(host)placeHost(); return; }
    if(editor!==target) { clear(); editor=target; }
    if(host)placeHost();
    schedule();
  },true);
  document.addEventListener('input',event=>{
    if(event.target===host)return;
    const target=U.editorRoot(event.target);
    if (U.editorRoot(document.activeElement) !== target) return;
    if(U.isEligible(target)) { if(editor!==target)clear(); editor=target;if(host)placeHost();schedule(); }
  },true);
  document.addEventListener('compositionstart',()=>{composing=true;clearTimeout(timer);timer=null;requestId++;},true);
  document.addEventListener('compositionend',()=>{composing=false;if(editor)schedule();},true);
  document.addEventListener('keydown',event=>{if(event.key==='Escape')closeCard();},true);
  addEventListener('scroll',requestRender,true); addEventListener('resize',requestRender);
  document.addEventListener('fullscreenchange',()=>{if(host)placeHost();requestRender();});
  document.addEventListener('close',()=>{if(host)placeHost();requestRender();},true);
  document.addEventListener('toggle',requestRender,true);
  document.addEventListener('transitionend',requestRender,true);
  window.visualViewport?.addEventListener('resize',requestRender);
  window.visualViewport?.addEventListener('scroll',requestRender);
  chrome.storage.onChanged.addListener((changes,area)=>{
    if(area!=='local')return;
    const changed=Object.keys(settings).filter(key=>changes[key]);
    if(!changed.length)return;
    for(const key of changed)settings[key]=changes[key].newValue;
    sanitizeSettings();applyTheme();
    if(!allowed())clear();
    else if(editor && changed.some(key=>['enabled','language','dictionary','pausedSites'].includes(key)))schedule();
  });
  chrome.storage.local.get(Object.keys(settings)).then(stored=>{
    settings={...settings,...stored};
    sanitizeSettings();
    settingsLoaded=true;
    U.rememberPasswordFields(document);
    const active=U.editorRoot(document.activeElement);
    if(U.isEligible(active)){editor=active;schedule();}
  });
})();
