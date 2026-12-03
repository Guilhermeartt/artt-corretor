(() => {
  'use strict';
  const U = globalThis.arttText;
  const newRewriteToken = () => Array.from(crypto.getRandomValues(new Uint8Array(16)), byte => byte.toString(16).padStart(2,'0')).join('');
  const hostname = location.hostname;
  let settings = {enabled: true, language: 'pt-BR', dictionary: [], pausedSites: []};
  let settingsLoaded = false, composing = false;
  let editor = null, snapshot = null, matches = [], requestId = 0, timer = null;
  let committed = null;
  // Findings kept on screen after a suggestion is applied, until the background
  // recheck of the edited sentences confirms or replaces them.
  let optimistic = null;
  let cardMatch = null, cardRect = null;
  let aiRequestId = 0, activeRewriteToken = null;
  let host = null, shadow = null, overlay = null, badge = null, card = null;
  let state = '', renderPending = false;
  const editorObserver = new ResizeObserver(requestRender);
  const layoutObserver = new MutationObserver(requestRender);
  let observedNodes = [];
  let layoutPoll = null, lastEditorRect = null;
  const ERROR_MESSAGES = {
    BACKEND_UNAVAILABLE: 'Inicie o motor local com Iniciar-Motor.command do pacote artt para revisar.',
    TIMEOUT: 'O motor local demorou para responder. Tente novamente.',
    SERVER_ERROR: 'O motor local retornou um erro. Reinicie o motor local.',
    INVALID_RESPONSE: 'A resposta do motor local não pôde ser lida.',
    INVALID_TEXT: 'Revise um texto entre 1 e 20.000 caracteres.',
    EXTENSION_RELOADED: 'artt · recarregue esta página (a extensão foi atualizada)'
  };
  const AI_ERRORS = {EXTENSION_RELOADED:'A extensão artt foi atualizada. Recarregue esta página para continuar.',AI_UNAVAILABLE:'A IA local está indisponível. Inicie o Ollama e o modelo configurado. A revisão normal continua disponível.',AI_BUSY:'A IA local está ocupada. Tente novamente.',TIMEOUT:'A IA local demorou para responder.',BACKEND_UNAVAILABLE:'O motor local está indisponível.',INVALID_RESPONSE:'A IA local enviou uma resposta inválida.',UNSAFE_REWRITE:'A IA não propôs uma correção segura; texto original preservado.'};
  // After the extension is reloaded or updated, pages opened before keep an
  // orphaned script whose messages throw; that is not an engine failure.
  function sendFailure() {
    let alive = false;
    try { alive = !!chrome.runtime.id; } catch (_) {}
    return {ok:false,error:alive ? 'BACKEND_UNAVAILABLE' : 'EXTENSION_RELOADED'};
  }
  function allowed() { return settingsLoaded && settings.enabled && !settings.pausedSites.includes(hostname); }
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
        if (points.some(x=>document.elementsFromPoint(x,top+height/2).some(element=>element!==host && element.getRootNode()!==shadow && element.closest('button,input,textarea,select,label,[role="switch"]')))) return false;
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
    layoutObserver.disconnect();observedNodes=nodes;
    for (const node of nodes) {
      editorObserver.observe(node);
      layoutObserver.observe(node,{attributes:true,childList:true,attributeFilter:['class','style','hidden','open','inert','aria-hidden']});
    }
    if (editor && !layoutPoll) layoutPoll=setInterval(() => {
      if (!editor || !editor.isConnected || !allowed()) {requestRender();return;}
      const rect=editor.getBoundingClientRect();
      if (!lastEditorRect || ['left','top','right','bottom'].some(key=>Math.abs(rect[key]-lastEditorRect[key])>0.5)) requestRender();
    },200);
  }
  function initUI() {
    if (host) {placeHost();return;}
    host = document.createElement('div');
    host.setAttribute('data-artt-overlay', '');
    host.style.cssText = 'position:fixed;inset:0;z-index:2147483646;pointer-events:none;';
    shadow = host.attachShadow({mode: 'open'});
    const style = document.createElement('style');
    style.textContent = `
      :host {all:initial; font-family:'Archivo','Helvetica Neue',Helvetica,Arial,system-ui,sans-serif;
        --panel:#fff;--ink:#111110;--muted:#66655B;--line:#DEDCD0;--accent:#FFD500;--on-accent:#111110;--soft:#FFF3A6;--soft-line:#E3BE00;--red:#C62F3F;--focus:#111110;}
      @media (prefers-color-scheme:dark) {:host {--panel:#161614;--ink:#F5F4EC;--muted:#A9A89C;--line:#33332E;--soft:#3A3300;--soft-line:#8A7400;--red:#FF8F86;--focus:#FFD500;}}
      * {box-sizing:border-box;}
      #overlay {position:fixed;inset:0;pointer-events:none;overflow:hidden;}
      .line {position:fixed;margin:0;padding:0;border:0;border-bottom:2px solid #db6675;background:transparent;pointer-events:auto;cursor:pointer;min-height:3px;}
      .line:hover,.line:focus-visible {border-bottom-width:3px;background:#db667522;}
      .mirror {position:fixed;color:transparent;pointer-events:none;overflow:hidden;background:transparent;}
      .mark {color:transparent;border-bottom:2px solid #db6675;pointer-events:auto;cursor:pointer;}
      #badge {position:fixed;display:inline-flex;align-items:center;gap:6px;border:1px solid var(--line);border-radius:999px;background:color-mix(in srgb,var(--panel) 88%,transparent);color:var(--muted);backdrop-filter:blur(6px);padding:3px 9px 3px 8px;min-height:24px;font:500 10.5px/1.3 'Archivo','Helvetica Neue',Arial,sans-serif;letter-spacing:.1px;pointer-events:auto;cursor:pointer;box-shadow:none;max-width:170px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;opacity:.7;transition:opacity .18s,color .18s,border-color .18s;animation:arttIn .25s ease-out;}
      #badge[hidden] {display:none;}
      #badge::before {content:"";flex:none;width:5px;height:5px;border-radius:50%;background:var(--accent);}
      #badge:hover,#badge:focus-visible {opacity:1;color:var(--ink);border-color:var(--soft-line);}
      #badge[data-has-matches="true"] {opacity:.95;color:var(--ink);}
      #badge[data-has-matches="true"]::before {background:var(--red);}
      @keyframes arttIn {from {opacity:0;transform:translateY(3px);} to {opacity:.7;transform:none;}}
      @media (prefers-reduced-motion:reduce) {#badge {animation:none;transition:none;}}
      #card {position:fixed;width:300px;max-width:calc(100vw - 20px);max-height:65vh;overflow:auto;padding:14px;border-radius:6px;background:var(--panel);border:1px solid var(--line);border-top:4px solid var(--accent);color:var(--ink);box-shadow:0 12px 34px #0005;pointer-events:auto;font:13px/1.45 'Archivo','Helvetica Neue',Arial,sans-serif;}
      .top {display:flex;align-items:center;justify-content:space-between;margin-bottom:12px;gap:12px;}
      .brand {font-weight:900;font-size:18px;color:var(--ink);letter-spacing:-.7px;}
      .brand::after {content:"";display:inline-block;width:5px;height:5px;margin-left:2px;background:var(--accent);}
      .close {border:0;background:transparent;color:var(--muted);cursor:pointer;font-size:20px;padding:0 4px;}
      .label {font-size:11px;font-weight:700;text-transform:uppercase;letter-spacing:.8px;color:var(--muted);}
      .message {margin:8px 0 13px;overflow-wrap:anywhere;}
      .suggestions {display:flex;flex-wrap:wrap;gap:7px;margin:10px 0;}
      .suggest {border:1px solid var(--soft-line);background:var(--soft);color:var(--ink);border-radius:4px;padding:7px 11px;min-height:30px;cursor:pointer;font:700 13px 'Archivo','Helvetica Neue',Arial,sans-serif;}
      .suggest:hover {background:var(--accent);color:var(--on-accent);}
      .secondary {border:1.5px solid var(--ink);background:transparent;color:var(--ink);border-radius:4px;padding:6px 9px;cursor:pointer;font:600 12px 'Archivo','Helvetica Neue',Arial,sans-serif;}
      .note {color:var(--muted);font-size:12px;margin-top:10px;}
      .excerpt {color:var(--red);font-weight:700;overflow-wrap:anywhere;}
      .ai-preview {white-space:pre-wrap;overflow-wrap:anywhere;max-height:110px;overflow:auto;padding:8px;border:1px solid var(--line);border-radius:4px;margin:6px 0 10px;}
      button:focus-visible {outline:3px solid var(--focus);outline-offset:3px;}
    `;
    overlay = document.createElement('div'); overlay.id = 'overlay';
    badge = document.createElement('button'); badge.id = 'badge'; badge.type = 'button'; badge.hidden = true;
    badge.addEventListener('click', () => {
      if (matches.length) showMatch(matches[0], badge.getBoundingClientRect());
      else showInfo(state || 'Escreva em um campo de texto para revisar em português.');
    });
    shadow.append(style, overlay, badge);
    placeHost();
  }
  function clear() {
    requestId++; clearTimeout(timer); matches = []; snapshot = null; committed = null; optimistic = null; state = '';
    for (const node of observedNodes) editorObserver.unobserve(node);
    layoutObserver.disconnect();observedNodes=[];
    clearInterval(layoutPoll);layoutPoll=null;lastEditorRect=null;
    if (overlay) overlay.replaceChildren();
    if (badge) badge.hidden = true;
    closeCard();
  }
  function closeCard() {
    if (activeRewriteToken) chrome.runtime.sendMessage({type:'artt-cancel-rewrite',requestToken:activeRewriteToken}).catch(()=>{});
    activeRewriteToken=null; aiRequestId++; if (card) card.remove(); card = null; cardMatch = null; cardRect = null;
  }
  function newCard(rect) {
    initUI(); closeCard();
    card = document.createElement('section'); card.id = 'card'; card.setAttribute('role','dialog'); card.setAttribute('aria-label','Revisão artt');
    const top = document.createElement('div'); top.className = 'top';
    const brand = document.createElement('span'); brand.className = 'brand'; brand.textContent = 'artt';
    const close = document.createElement('button'); close.className = 'close'; close.textContent = '×'; close.type = 'button'; close.setAttribute('aria-label','Fechar sugestão'); close.onclick = closeCard;
    top.append(brand, close); card.append(top); shadow.append(card);
    const position = rect || badge.getBoundingClientRect(), bounds=viewportBounds();
    const geometry=hostCoordinates(0,0), viewportWidth=bounds.right-bounds.left;
    const cardWidth=Math.min(300*geometry.scaleX,viewportWidth-20);
    const estimatedHeight=Math.min(270*geometry.scaleY,(bounds.bottom-bounds.top)*.65);
    const left=Math.max(bounds.left+10,Math.min(position.left,bounds.right-cardWidth-10));
    const topPosition=Math.max(bounds.top+10,Math.min(position.bottom+8,bounds.bottom-estimatedHeight-10));
    const local=hostCoordinates(left,topPosition);
    card.style.width=cardWidth/local.scaleX+'px';
    card.style.left=local.left+'px'; card.style.top=local.top+'px';
    card.style.maxHeight=Math.max(40,Math.min((bounds.bottom-bounds.top)*.65,bounds.bottom-topPosition-10))/local.scaleY+'px';
    return card;
  }
  function appendText(parent, tag, text, className) {
    const el = document.createElement(tag); el.textContent = text; if (className) el.className = className; parent.append(el); return el;
  }
  function showInfo(message) {
    const panel = newCard();
    appendText(panel,'div','PORTUGUÊS • MOTOR LOCAL','label');
    appendText(panel,'p',message,'message');
    addAIButton(panel);
    if (state.startsWith('Inicie o motor')) appendText(panel,'p','Conexão exclusiva: 127.0.0.1:8081. Nenhum texto é enviado à nuvem.','note');
  }
  function stale() { return !editor || !editor.isConnected || !snapshot || U.readEditor(editor).text !== snapshot.text; }
  async function addDictionary(match) {
    if (stale()) { showInfo('O texto mudou. Aguarde uma nova revisão.'); return; }
    const word = U.normalizeWord(snapshot.text.slice(match.offset, match.offset + match.length));
    const stored = await chrome.storage.local.get('dictionary');
    const dictionary = [...new Set([...(stored.dictionary || []), word])];
    await chrome.storage.local.set({dictionary});
    settings.dictionary = dictionary;
    matches = matches.filter(m => !U.shouldIgnore(m, snapshot.text, new Set(dictionary)));
    closeCard(); render();
  }
  async function copySuggestion(value, button) {
    try { await navigator.clipboard.writeText(value); button.textContent = 'Copiado'; }
    catch (_) {
      const text = document.createElement('textarea'); text.value = value; text.readOnly = true;
      text.style.cssText = 'width:100%;min-height:50px;color:#14273a;background:#fff;border-radius:6px;padding:8px;';
      card.append(text); text.focus(); text.select();
      appendText(card, 'p', 'Use Ctrl+C ou ⌘C para copiar este trecho.', 'note');
    }
  }
  function addAIButton(panel) {
    if (!snapshot || !editor || stale() || !snapshot.text.trim()) return;
    const improve = document.createElement('button'); improve.type='button'; improve.className='secondary'; improve.textContent='Melhorar com IA'; panel.append(improve);
    improve.onclick=async()=>{
      const original=snapshot.text, target=editor, ownId=requestId, language=settings.language, ownAI=++aiRequestId;
      if (original.length>4000) {showInfo('A IA aceita até 4.000 caracteres. Selecione um trecho menor no editor.');return;}
      improve.disabled=true;improve.textContent='Consultando IA local…';
      const requestToken=newRewriteToken();activeRewriteToken=requestToken;
      let result;
      try {result=await chrome.runtime.sendMessage({type:'artt-rewrite',text:original,language,automatic:true,requestToken});}
      catch (_) {result=sendFailure();}
      if (ownAI!==aiRequestId || ownId!==requestId || target!==editor || !target.isConnected || U.readEditor(target).text!==original || !allowed()) return;
      activeRewriteToken=null;
      if (!result || !result.ok) {showInfo(AI_ERRORS[result&&result.error]||'Não foi possível melhorar com IA local.');return;}
      if (typeof result.text!=='string' || !result.text.trim() || result.text.length>4000) {showInfo(AI_ERRORS.INVALID_RESPONSE);return;}
      const preview=newCard();
      const previewAI=aiRequestId;
      appendText(preview,'div','SUGESTÃO DA IA LOCAL','label');
      appendText(preview,'div','Original','label');
      appendText(preview,'div',original,'ai-preview');
      appendText(preview,'div','Sugestão','label');
      appendText(preview,'div',result.text,'ai-preview');
      const fullRange = !snapshot.simple && U.chatGPTEditorSupport(target, hostname) && U.rangeFor(U.readEditor(target), 0, original.length, document);
      if (snapshot.simple || fullRange) {
        const apply=document.createElement('button');apply.type='button';apply.className='suggest';apply.textContent='Aplicar no campo';
        apply.onclick=async()=>{
          if (previewAI!==aiRequestId || ownId!==requestId || target!==editor || U.readEditor(target).text!==original) {showInfo('O texto mudou. Solicite uma nova sugestão.');return;}
          if (snapshot.simple) {
            const beforeInput=new InputEvent('beforeinput',{bubbles:true,cancelable:true,inputType:'insertReplacementText',data:result.text});
            if (!target.dispatchEvent(beforeInput) || U.readEditor(target).text!==original) {showInfo('Este editor não permitiu a alteração.');return;}
            target.focus();
            const prototype=target.tagName==='TEXTAREA'?HTMLTextAreaElement.prototype:HTMLInputElement.prototype;
            Object.getOwnPropertyDescriptor(prototype,'value').set.call(target,result.text);
            target.setSelectionRange(result.text.length,result.text.length);
            target.dispatchEvent(new InputEvent('input',{bubbles:true,inputType:'insertReplacementText',data:result.text}));
          } else {
            const pending = replaceInRichEditor(target, original, 0, original.length, result.text);
            const verificationId = requestId;
            if (!await pending) {
              if (target!==editor || !target.isConnected || !allowed() || verificationId!==requestId) return;
              showInfo('O ChatGPT não aceitou a alteração. Revise o texto e tente novamente.'); return;
            }
            if (verificationId!==requestId) return;
          }
          if (target!==editor || !target.isConnected || !allowed()) return;
          closeCard();schedule();
        };preview.append(apply);
      } else {
        const copy=document.createElement('button');copy.type='button';copy.className='suggest';copy.textContent='Copiar sugestão';copy.onclick=()=>copySuggestion(result.text,copy);preview.append(copy);
        appendText(preview,'p','Este editor usa formatação. Cole a sugestão após conferir o resultado.','note');
      }
      const discard=document.createElement('button');discard.type='button';discard.className='secondary';discard.textContent='Descartar';discard.onclick=closeCard;preview.append(discard);
    };
  }
  function showMatch(match, rect) {
    if (stale()) { schedule(); return; }
    const panel = newCard(rect);
    cardMatch = match; cardRect = rect;
    if (matches.length > 1) {
      const navigation = document.createElement('div'); navigation.className = 'top';
      const index = matches.indexOf(match);
      const previous = document.createElement('button'); previous.type = 'button'; previous.className = 'secondary'; previous.textContent = '←'; previous.setAttribute('aria-label','Sugestão anterior');
      previous.onclick = () => showMatch(matches[(index - 1 + matches.length) % matches.length],rect);
      const count = document.createElement('span'); count.className = 'note'; count.textContent = `${index + 1} / ${matches.length}`;
      const next = document.createElement('button'); next.type = 'button'; next.className = 'secondary'; next.textContent = '→'; next.setAttribute('aria-label','Próxima sugestão');
      next.onclick = () => showMatch(matches[(index + 1) % matches.length],rect);
      navigation.append(previous,count,next); panel.append(navigation);
    }
    appendText(panel,'div',U.issueLabel(match).toLocaleUpperCase('pt-BR'),'label');
    appendText(panel,'div',snapshot.text.slice(match.offset,match.offset+match.length) || 'Ponto de inserção','excerpt');
    appendText(panel,'p',match.message,'message');
    const safeRange = snapshot.simple || ((snapshot.supported || U.chatGPTEditorSupport(editor, hostname) || U.whatsAppEditorSupport(editor, hostname)) && U.rangeFor(snapshot, match.offset, match.length, document));
    const suggestions = document.createElement('div'); suggestions.className = 'suggestions'; panel.append(suggestions);
    for (const replacement of match.replacements) {
      if (!safeRange && replacement.value === '') {
        appendText(suggestions,'p','Remova o trecho destacado manualmente.','note');
        continue;
      }
      const button = document.createElement('button'); button.type = 'button'; button.className = 'suggest';
      button.textContent = (safeRange ? '' : 'Copiar: ') + (replacement.value || '(remover)');
      button.onclick = () => safeRange ? applyMatch(match, replacement.value) : copySuggestion(replacement.value, button);
      suggestions.append(button);
    }
    if (!match.replacements.length) appendText(panel,'p','Sem substituição automática. Revise o trecho manualmente.','note');
    if (!safeRange) appendText(panel,'p','Este editor usa formatação ou um modelo próprio. Copie a sugestão e aplique no editor.','note');
    if (match.rule.issueType === 'misspelling') {
      const ignore = document.createElement('button'); ignore.type = 'button'; ignore.className = 'secondary'; ignore.textContent = 'Adicionar ao meu dicionário'; ignore.onclick = () => addDictionary(match); panel.append(ignore);
    }
    addAIButton(panel);
  }
  async function replaceInRichEditor(target, expected, offset, length, replacement) {
    if (!target.isConnected || U.readEditor(target).text !== expected) return false;
    const desired = U.replaceChecked(expected, expected, offset, length, replacement);
    if (desired === null) return false;
    if (desired === expected) return true;
    target.focus();
    const current = U.readEditor(target);
    if (!target.isConnected || current.text !== expected || !(current.supported || U.chatGPTEditorSupport(target, hostname) || U.whatsAppEditorSupport(target, hostname))) return false;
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
  async function applyMatch(match, replacement) {
    if (stale()) { showInfo('O texto mudou. Aguarde uma nova revisão antes de aplicar.'); schedule(); return; }
    const target = editor;
    const before = snapshot.text;
    const after = U.replaceChecked(before, before, match.offset, match.length, replacement);
    if (after === null) return;
    // Set before editing: the editor's own input event already triggers schedule().
    const kept = {editor:target,language:settings.language,text:after,matches:U.matchesAfterEdit(matches,match,replacement)};
    optimistic = kept;
    const abandon = () => { if (optimistic === kept) optimistic = null; };
    if (snapshot.simple) {
      const beforeInput = new InputEvent('beforeinput', {bubbles:true,cancelable:true,inputType:'insertReplacementText',data:replacement});
      if (!target.dispatchEvent(beforeInput)) { abandon(); showInfo('Este editor não permitiu a alteração. Aplique a sugestão manualmente.'); return; }
      target.focus();
      if (U.readEditor(target).text !== before) { abandon(); showInfo('O texto mudou. Aguarde uma nova revisão antes de aplicar.'); schedule(); return; }
      const prototype = target.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
      Object.getOwnPropertyDescriptor(prototype,'value').set.call(target,after);
      target.setSelectionRange(match.offset + replacement.length, match.offset + replacement.length);
      target.dispatchEvent(new InputEvent('input',{bubbles:true,inputType:'insertReplacementText',data:replacement}));
    } else {
      if (!(snapshot.supported || U.chatGPTEditorSupport(target, hostname) || U.whatsAppEditorSupport(target, hostname))) {
        abandon(); showInfo('Este editor não aceitou a substituição. Revise o texto e tente novamente.'); return;
      }
      const pending = replaceInRichEditor(target, before, match.offset, match.length, replacement);
      const verificationId = requestId;
      if (!await pending) {
        abandon();
        if (target !== editor || !target.isConnected || !allowed() || verificationId !== requestId) return;
        showInfo('Este editor não aceitou a substituição. Revise o texto e tente novamente.'); schedule(); return;
      }
      if (verificationId !== requestId) return;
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
    badge.textContent = state ? (state.startsWith('artt ·') ? state : 'artt · verificar motor') : (matches.length ? `artt · ${matches.length} sugest${matches.length === 1 ? 'ão' : 'ões'}` : 'artt · texto revisado');
    badge.dataset.hasMatches = String(matches.length > 0);
    badge.hidden=!placeBadge(visible);
    badge.title = state || 'Abrir sugestões de português';
    if (!matches.length || stale()) return;
    if (!snapshot.simple) {
      for (const match of matches) {
        if (match.length === 0) continue;
        const range = U.rangeFor(snapshot,match.offset,match.length,document);
        if (!range) continue;
        for (const lineRect of range.getClientRects()) {
          const clipped={left:Math.max(lineRect.left,visible.left),top:Math.max(lineRect.top,visible.top),right:Math.min(lineRect.right,visible.right),bottom:Math.min(lineRect.bottom,visible.bottom)};
          if (clipped.right-clipped.left < 1 || clipped.bottom-clipped.top < 1) continue;
          const line = document.createElement('button'); line.type = 'button'; line.className = 'line'; line.title = match.message; line.setAttribute('aria-label','Revisar: '+snapshot.text.slice(match.offset,match.offset+match.length));
          const local=hostCoordinates(clipped.left,clipped.top);
          line.style.left=local.left+'px';line.style.top=local.top+'px';line.style.width=(clipped.right-clipped.left)/local.scaleX+'px';line.style.height=(clipped.bottom-clipped.top)/local.scaleY+'px';
          line.onclick = () => showMatch(match,lineRect); overlay.append(line);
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
      const span=document.createElement('span'); span.className='mark'; span.textContent=snapshot.text.slice(match.offset,match.offset+match.length); span.title=match.message;
      span.addEventListener('click',()=>showMatch(match,span.getBoundingClientRect())); inner.append(span); cursor=match.offset+match.length;
    }
    inner.append(document.createTextNode(snapshot.text.slice(cursor))); mirror.append(inner); overlay.append(mirror);
  }
  function requestRender() {
    if (renderPending) return; renderPending=true;
    requestAnimationFrame(()=>{renderPending=false;render();});
  }
  async function runCheck() {
    if (!allowed() || !editor || !editor.isConnected || !U.isEligible(editor)) { clear(); return; }
    const target = editor, current = U.readEditor(target), ownId = ++requestId;
    const baseline = committed && committed.editor === target && committed.language === settings.language ? committed : null;
    const plan = baseline ? U.incrementalPlan(baseline.text,current.text,baseline.matches) : null;
    snapshot = current;
    const shown = pendingMatches(current.text, plan ? plan.preserved : []);
    matches = shown.list;
    // A quiet recheck keeps the card of the next finding open while it runs.
    if (!(shown.quiet && cardMatch && !activeRewriteToken)) closeCard();
    if (!current.text.trim()) { state=''; if(overlay)overlay.replaceChildren(); if(badge)badge.hidden=true; return; }
    if (current.text.length > 20000) { state='artt · limite de 20.000 caracteres'; render(); return; }
    if (plan && plan.unchanged) { state=''; render(); return; }
    if (plan && !plan.request.trim()) { committed={editor:target,language:settings.language,text:current.text,matches:plan.preserved}; optimistic=null; matches=pendingMatches(current.text,plan.preserved).list; state=''; refreshCard(); render(); return; }
    state=shown.quiet ? '' : 'artt · revisando…'; render();
    let result;
    try { result = await chrome.runtime.sendMessage({type:'artt-check',text:plan ? plan.request : current.text,language:settings.language,automatic:true}); }
    catch (_) { result=sendFailure(); }
    if (ownId !== requestId || editor !== target || U.readEditor(target).text !== current.text || !allowed()) return;
    if (result && result.error === 'PAUSED') { clear(); return; }
    if (!result || !result.ok) { state=ERROR_MESSAGES[result && result.error] || 'Não foi possível revisar. Verifique o motor local artt.'; render(); return; }
    const dictionary = new Set(settings.dictionary.map(U.normalizeWord));
    const allMatches=plan ? U.mergeIncremental(plan,result.matches) : result.matches;
    committed={editor:target,language:settings.language,text:current.text,matches:allMatches};
    optimistic=null;
    const confirmed=allMatches.filter(m=>!U.shouldIgnore(m,current.text,dictionary));
    // Same findings as already shown: keep the objects so an open card stays valid.
    if (JSON.stringify(confirmed)!==JSON.stringify(matches)) { matches=confirmed; refreshCard(); }
    state=''; render();
  }
  // What to show while a check is pending. After an applied suggestion the rest
  // of the last scan stays visible (quiet); otherwise only what the edit left intact.
  function pendingMatches(text, fallback) {
    const dictionary=new Set(settings.dictionary.map(U.normalizeWord));
    let list=fallback, quiet=false;
    if (optimistic && optimistic.editor===editor && optimistic.language===settings.language) {
      quiet=optimistic.text===text;
      list=quiet ? optimistic.matches : U.incrementalPlan(optimistic.text,text,optimistic.matches).preserved;
    } else optimistic=null;
    return {list:list.filter(m=>!U.shouldIgnore(m,text,dictionary)),quiet};
  }
  function refreshCard() {
    if (!card || !cardMatch || activeRewriteToken) return;
    const again=matches.find(m=>U.sameMatch(m,cardMatch));
    if (again) showMatch(again,cardRect); else closeCard();
  }
  function schedule() {
    requestId++; clearTimeout(timer); closeCard();
    if (editor && committed && committed.editor===editor && committed.language===settings.language) {
      snapshot=U.readEditor(editor);
      const plan=U.incrementalPlan(committed.text,snapshot.text,committed.matches);
      const shown=pendingMatches(snapshot.text,plan.preserved);
      matches=shown.list;
      state=plan.unchanged || shown.quiet ? '' : 'artt · revisando…';
      render();
    } else { matches=[]; if(overlay)overlay.replaceChildren(); if(badge)badge.hidden=true; }
    if(allowed() && editor && !composing)timer=setTimeout(runCheck,700);
  }
  document.addEventListener('focusin', event => {
    if (event.target === host) return;
    const target=U.editorRoot(event.target);
    if (!U.isEligible(target)) { editor=null; clear(); if(host)placeHost(); return; }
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
  document.addEventListener('compositionstart',()=>{composing=true;clearTimeout(timer);requestId++;},true);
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
    for(const key of Object.keys(settings))if(changes[key])settings[key]=changes[key].newValue;
    if(!allowed())clear();else if(editor)schedule();
  });
  chrome.storage.local.get(Object.keys(settings)).then(stored=>{
    settings={...settings,...stored};
    settingsLoaded=true;
    const active=U.editorRoot(document.activeElement);
    if(U.isEligible(active)){editor=active;schedule();}
  });
})();
