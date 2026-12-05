(function (root) {
  'use strict';
  const BLOCKS = new Set(['DIV', 'P', 'LI', 'UL', 'OL', 'H1', 'H2', 'H3', 'H4', 'H5', 'H6', 'BLOCKQUOTE', 'PRE']);
  const ALLOWED = new Set(['DIV','P','SPAN','BR','B','STRONG','I','EM','U','S','DEL','SUB','SUP','UL','OL','LI','H1','H2','H3','H4','H5','H6','BLOCKQUOTE','PRE','CODE','A','FONT']);
  const MODEL_SELECTOR = '[data-slate-editor], [data-lexical-editor], [data-block], .ProseMirror, .ql-editor, .ck-editor__editable, .monaco-editor, [role="textbox"][data-editor]';
  // Names that mark a field as private (any kind of field) or as an identifier (single-line
  // inputs only, so that the body of an e-mail is still reviewed).
  const SENSITIVE = /(?:pass(?:word|wd|code|phrase)|(?<![a-z])(?:pass|pwd|pin|otp|totp|2fa|mfa|cvv2?|cvc2?|ssn|iban|rg|cnh|pix)(?![a-z])|senha|secret|segredo|token|api.?key|one.?time|verifica(?:tion|ção|cao)|security.?code|c[oó]digo|credit.?card|card.?(?:number|holder)|cc.?(?:num|exp|csc)|cart[aã]o|cpf|cnpj|social.?security|passport|passaporte)/i;
  const IDENTITY = /(?:e-?mail|login|usu[aá]rio|user.?name|telefone|celular|phone)/i;
  const PRIVATE_AUTOCOMPLETE = new Set(['current-password','new-password','one-time-code','webauthn','username','email','tel','tel-national','tel-country-code','tel-area-code','tel-local','tel-extension']);
  const MAX_DICTIONARY_WORDS = 5000, MAX_WORD_LENGTH = 60;
  // Inputs that were a password field at some point stay private after a "show password" toggle.
  const seenPassword = new WeakSet();
  function rememberPasswordFields(root) {
    for (const field of root.querySelectorAll('input[type="password"]')) seenPassword.add(field);
  }
  function unicodeBoundary(text, offset) {
    const before=text.charCodeAt(offset-1),after=text.charCodeAt(offset);
    return !(before>=0xD800 && before<=0xDBFF && after>=0xDC00 && after<=0xDFFF);
  }
  function validRange(text, offset, length) {
    return typeof text === 'string' && Number.isInteger(offset) && Number.isInteger(length) && offset >= 0 && length >= 0 && offset + length <= text.length && unicodeBoundary(text,offset) && unicodeBoundary(text,offset+length);
  }
  function replaceChecked(current, snapshot, offset, length, replacement) {
    if (current !== snapshot || !validRange(snapshot, offset, length) || typeof replacement !== 'string') return null;
    return current.slice(0, offset) + replacement + current.slice(offset + length);
  }
  function normalizeWord(word) { return String(word).normalize('NFC').toLocaleLowerCase('pt-BR').trim(); }
  function shouldIgnore(match, text, words) {
    return match.rule && match.rule.issueType === 'misspelling' && words.has(normalizeWord(text.slice(match.offset, match.offset + match.length)));
  }
  // The personal dictionary as it may be stored: single words, bounded in size and number.
  function cleanDictionary(words) {
    const kept = new Set();
    for (const raw of Array.isArray(words) ? words : []) {
      if (kept.size >= MAX_DICTIONARY_WORDS) break;
      const word = normalizeWord(raw);
      if (word && word.length <= MAX_WORD_LENGTH && !/\s/.test(word)) kept.add(word);
    }
    return [...kept];
  }
  function sentenceBoundaries(text) {
    const boundaries=[0];
    const pattern=/(?:[.!?]+(?:[ \t]+|(?=\n)|$)|\n+)/g;
    for (const found of text.matchAll(pattern)) if (found.index + found[0].length > boundaries[boundaries.length-1]) boundaries.push(found.index + found[0].length);
    if (boundaries[boundaries.length-1] !== text.length) boundaries.push(text.length);
    return boundaries;
  }
  // Every check sends the whole text. While the answer is on its way, the findings outside
  // the edited sentences (and their neighbours) stay on screen, shifted by the size of the edit.
  function carryOver(oldText, text, oldMatches) {
    if (oldText === text) return {unchanged:true,matches:oldMatches.slice()};
    let prefix=0;
    while (prefix<oldText.length && prefix<text.length && oldText[prefix]===text[prefix]) prefix++;
    let suffix=0;
    while (suffix<oldText.length-prefix && suffix<text.length-prefix && oldText[oldText.length-1-suffix]===text[text.length-1-suffix]) suffix++;
    const boundaries=sentenceBoundaries(text);
    const before=boundaries.filter(offset=>offset<=prefix);
    const start=before[Math.max(0,before.length-2)];
    const after=boundaries.filter(offset=>offset>=text.length-suffix);
    const end=after[Math.min(1,after.length-1)];
    const delta=text.length-oldText.length, oldEnd=end-delta;
    const matches=oldMatches.filter(match=>match.offset+match.length<start || match.offset>oldEnd).map(match=>
      match.offset>oldEnd ? {...match,offset:match.offset+delta} : match);
    return {unchanged:false,matches};
  }
  // After one suggestion is applied, the other findings of the last scan stay
  // valid: drop the applied one (and anything overlapping the replaced range)
  // and shift what comes after it. The background recheck confirms them later.
  function matchesAfterEdit(oldMatches, applied, replacement) {
    const end=applied.offset+applied.length, delta=replacement.length-applied.length;
    const kept=[];
    for (const match of oldMatches) {
      if (match===applied) continue;
      if (match.offset>=end && !(match.length===0 && match.offset===applied.offset)) kept.push({...match,offset:match.offset+delta});
      else if (match.offset+match.length<=applied.offset && match.offset<applied.offset) kept.push(match);
    }
    return kept;
  }
  function sameMatch(left, right) {
    return left.offset===right.offset && left.length===right.length && (left.rule&&left.rule.id)===(right.rule&&right.rule.id);
  }
  function issueLabel(match) {
    const rule = match && match.rule || {};
    if ((rule.category && rule.category.id === 'PUNCTUATION') || rule.issueType === 'punctuation') return 'Pontuação';
    if (rule.issueType === 'typographical') return 'Tipografia';
    if (rule.issueType === 'misspelling') return 'Ortografia';
    return 'Gramática e estilo';
  }
  function isEligible(el) {
    if (!el || el.nodeType !== 1 || el.disabled || el.readOnly || el.closest('[data-artt-ignore], [spellcheck="false"], [aria-hidden="true"]')) return false;
    const input = el.tagName === 'INPUT';
    if (input && el.type === 'password') { seenPassword.add(el); return false; }
    if (seenPassword.has(el)) return false;
    const tokens = (el.getAttribute('autocomplete') || '').toLowerCase().split(/\s+/);
    if (tokens.some(token => token.startsWith('cc-') || PRIVATE_AUTOCOMPLETE.has(token))) return false;
    if (input && ['numeric','decimal','tel','email','url'].includes((el.getAttribute('inputmode') || '').toLowerCase())) return false;
    // camelCase ids such as "userPin" are split so that the short names match as whole words.
    const names = [el.id, el.getAttribute('name'), el.getAttribute('aria-label'), el.getAttribute('placeholder')].filter(Boolean).join(' ').replace(/([a-z\d])([A-Z])/g, '$1 $2');
    if (SENSITIVE.test(names) || (input && IDENTITY.test(names))) return false;
    if (el.tagName === 'TEXTAREA') return true;
    if (input) return ['text', 'search'].includes(el.type);
    return el.isContentEditable && !el.closest('[contenteditable="false"]');
  }
  function editorRoot(el) {
    if (!el || !el.isContentEditable) return el;
    while (el.parentElement && el.parentElement.isContentEditable) el = el.parentElement;
    return el;
  }
  function plainEditorSupport(el) {
    if (!el.isContentEditable) return true;
    if (el.matches(MODEL_SELECTOR) || el.closest(MODEL_SELECTOR) || el.querySelector(MODEL_SELECTOR)) return false;
    return Array.from(el.querySelectorAll('*')).every(node => ALLOWED.has(node.tagName) && node.getAttribute('contenteditable') !== 'false' && node.getAttribute('spellcheck') !== 'false' && node.getAttribute('aria-hidden') !== 'true' && !node.hasAttribute('data-artt-ignore'));
  }
  function chatGPTEditorSupport(el, hostname) {
    return (hostname === 'chatgpt.com' || hostname === 'chat.openai.com') &&
      el && el.tagName === 'DIV' && el.isContentEditable &&
      el.matches('.ProseMirror[role="textbox"][contenteditable="true"][data-composer-markdown]') &&
      !!el.closest('[data-composer-input]') &&
      !el.closest('[data-artt-ignore], [spellcheck="false"]');
  }
  function whatsAppEditorSupport(el, hostname) {
    return hostname === 'web.whatsapp.com' &&
      el && el.tagName === 'DIV' && el.isContentEditable &&
      el.matches('div[contenteditable="true"][role="textbox"][data-lexical-editor="true"][data-testid="conversation-compose-box-input"]') &&
      !el.closest('[data-artt-ignore], [spellcheck="false"]') &&
      // Only text paragraphs can be mapped to LanguageTool offsets. Decorators,
      // mentions and other Lexical nodes may hide content from readEditor().
      Array.from(el.querySelectorAll('*')).every(node =>
        !node.hidden && !node.hasAttribute('data-artt-ignore') &&
        node.getAttribute('aria-hidden') !== 'true' &&
        node.getAttribute('contenteditable') !== 'false' &&
        node.getAttribute('spellcheck') !== 'false' &&
        ((node.tagName === 'P' && node.parentElement === el) ||
        (node.tagName === 'SPAN' && node.parentElement?.tagName === 'P' && node.hasAttribute('data-lexical-text')) ||
        (node.tagName === 'BR' && node.parentElement?.tagName === 'P' && !node.parentElement.textContent))
      );
  }
  function readEditor(el) {
    if (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA') return {text: el.value, segments: [], simple: true, supported: true};
    const segments = [];
    let text = '';
    function newline() {
      if (text && !text.endsWith('\n')) { segments.push({start: text.length, end: text.length + 1, synthetic: true}); text += '\n'; }
    }
    function walk(node) {
      if (node.nodeType === 3) {
        const value = node.nodeValue || '';
        if (value) { segments.push({node, start: text.length, end: text.length + value.length}); text += value; }
      } else if (node.nodeType === 1) {
        if (['SCRIPT','STYLE','TEMPLATE','NOSCRIPT'].includes(node.tagName) || node.hasAttribute('hidden')) { newline(); return; }
        if (node.getAttribute('spellcheck') === 'false' || node.getAttribute('aria-hidden') === 'true' || node.getAttribute('contenteditable') === 'false' || node.hasAttribute('data-artt-ignore')) { newline(); return; }
        if (node.tagName === 'BR') { segments.push({start: text.length, end: text.length + 1, synthetic: true}); text += '\n'; return; }
        if (BLOCKS.has(node.tagName)) newline();
        for (const child of node.childNodes) walk(child);
        if (BLOCKS.has(node.tagName)) newline();
      }
    }
    for (const child of el.childNodes) walk(child);
    if (segments.length && segments[segments.length - 1].synthetic && text.endsWith('\n')) { text = text.slice(0, -1); segments.pop(); }
    return {text, segments, simple: false, supported: plainEditorSupport(el)};
  }
  function rangeFor(snapshot, offset, length, ownerDocument) {
    if (!validRange(snapshot.text, offset, length) || snapshot.simple) return null;
    if (length === 0) {
      const point = snapshot.segments.find(s => s.node && s.start <= offset && s.end >= offset);
      if (!point) return null;
      const range = ownerDocument.createRange();
      range.setStart(point.node, offset - point.start);
      range.setEnd(point.node, offset - point.start);
      return range;
    }
    const end = offset + length;
    if (snapshot.segments.some(s => s.synthetic && s.start < end && s.end > offset)) return null;
    const first = snapshot.segments.find(s => s.node && s.start <= offset && s.end > offset);
    const last = snapshot.segments.find(s => s.node && s.start < end && s.end >= end);
    if (!first || !last) return null;
    const range = ownerDocument.createRange();
    range.setStart(first.node, offset - first.start);
    range.setEnd(last.node, end - last.start);
    return range;
  }
  const api = {validRange, replaceChecked, normalizeWord, shouldIgnore, cleanDictionary, carryOver, matchesAfterEdit, sameMatch, issueLabel, isEligible, rememberPasswordFields, editorRoot, plainEditorSupport, chatGPTEditorSupport, whatsAppEditorSupport, readEditor, rangeFor};
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.arttText = api;
})(typeof globalThis !== 'undefined' ? globalThis : this);
