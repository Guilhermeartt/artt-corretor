'use strict';
// The only address this extension ever talks to: the artt engine on this computer.
const ENGINE = 'http://127.0.0.1:8081';
const ENDPOINT = ENGINE + '/v2/check';
const REWRITE_ENDPOINT = ENGINE + '/v1/rewrite';
const HEALTH_ENDPOINT = ENGINE + '/v1/health';
const MAX_TEXT = 20000;
const MAX_REWRITE_TEXT = 4000;
// Chrome stops an extension service worker whose fetch waits more than 30 s for an answer.
const REWRITE_TIMEOUT = 28000;
const LANGUAGES = new Set(['pt-BR', 'pt-PT']);
// Error codes of /v1/rewrite that the card and the popup know how to explain.
const REWRITE_ERRORS = new Set(['UNSAFE_REWRITE', 'AI_UNAVAILABLE', 'AI_KEY_MISSING', 'AI_KEY_REJECTED', 'AI_PROVIDER_LIMIT',
  'AI_REQUEST_REJECTED', 'AI_NETWORK', 'AI_LIMIT', 'SUPERSEDED', 'TIMEOUT', 'ENGINE_STARTING', 'ENGINE_UNAVAILABLE']);
// host[:port] of the API service, as the engine reports it.
const AI_HOST = /^(?:[a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?|\[::1\])(?::\d{1,5})?$/;
const pendingRewrites = new Map();
function validHost(value) {
  return typeof value === 'string' && value.length <= 260 && AI_HOST.test(value) ? value : null;
}
function validateRequest(message) {
  if (!message || typeof message !== 'object' || message.type !== 'artt-check') return 'INVALID_REQUEST';
  if (typeof message.text !== 'string' || !message.text.trim() || message.text.length > MAX_TEXT) return 'INVALID_TEXT';
  if (!LANGUAGES.has(message.language)) return 'INVALID_LANGUAGE';
  if (message.url !== undefined || message.endpoint !== undefined) return 'INVALID_REQUEST';
  return null;
}
function validateRewriteRequest(message) {
  if (!message || typeof message !== 'object' || message.type !== 'artt-rewrite' || message.url !== undefined || message.endpoint !== undefined) return 'INVALID_REQUEST';
  if (typeof message.text !== 'string' || !message.text.trim() || message.text.length > MAX_REWRITE_TEXT) return 'INVALID_TEXT';
  if (!LANGUAGES.has(message.language)) return 'INVALID_LANGUAGE';
  // remote + remoteHost are the user's confirmation that the text may go to that API service.
  if ((message.remote !== undefined || message.remoteHost !== undefined) && (message.remote !== true || !validHost(message.remoteHost))) return 'INVALID_REQUEST';
  return null;
}
async function readJSON(response) {
  try { return await response.json(); } catch (_) { return null; }
}
async function rewrite(message, fetchFn = fetch, controller = new AbortController()) {
  const invalid = validateRewriteRequest(message);
  if (invalid) return {ok:false,error:invalid};
  const body = {text:message.text,language:message.language};
  if (message.remote === true) { body.remote = true; body.remoteHost = message.remoteHost; }
  const timer = setTimeout(() => controller.abort(), REWRITE_TIMEOUT);
  try {
    const response = await fetchFn(REWRITE_ENDPOINT, {method:'POST',body:JSON.stringify(body),headers:{'Content-Type':'application/json'},signal:controller.signal,credentials:'omit',redirect:'error',cache:'no-store'});
    const data = await readJSON(response);
    if (!response.ok) {
      const code = data && typeof data.error === 'string' ? data.error : null;
      // The engine names the API service it would send to; the text goes only after the user agrees.
      if (code === 'REMOTE_CONSENT_REQUIRED') return {ok:false,error:code,host:validHost(data.aiHost)};
      if (REWRITE_ERRORS.has(code)) return {ok:false,error:code};
      if (response.status === 503) return {ok:false,error:'AI_UNAVAILABLE'};
      if (response.status === 504) return {ok:false,error:'TIMEOUT'};
      if (response.status === 429) return {ok:false,error:'AI_LIMIT'};
      return {ok:false,error:'SERVER_ERROR'};
    }
    if (!data || typeof data.text !== 'string' || !data.text.trim() || data.text.length > MAX_REWRITE_TEXT) return {ok:false,error:'INVALID_RESPONSE'};
    return {ok:true,text:data.text,remote:data.remote === true,unchanged:data.unchanged === true};
  } catch (error) {
    return {ok:false,error:error.name === 'AbortError' ? 'TIMEOUT' : 'BACKEND_UNAVAILABLE'};
  } finally {clearTimeout(timer);}
}
// How the optional AI is set up on this computer, so the interface can say where a text would go.
async function aiStatus(fetchFn = fetch) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 4000);
  try {
    const response = await fetchFn(HEALTH_ENDPOINT, {method:'GET',signal:controller.signal,credentials:'omit',redirect:'error',cache:'no-store'});
    const data = await readJSON(response);
    if (response.status === 503 && data && data.status === 'starting') return {ok:true,starting:true,configured:false,remote:false,host:null,keyMissing:false};
    if (!response.ok || !data) return {ok:false,error:'SERVER_ERROR'};
    const remote = data.aiRemote === true, host = remote ? validHost(data.aiHost) : null;
    return {ok:true,starting:false,configured:data.aiConfigured === true && (!remote || host !== null),remote,host,keyMissing:data.aiKeyMissing === true};
  } catch (error) {
    return {ok:false,error:error.name === 'AbortError' ? 'TIMEOUT' : 'BACKEND_UNAVAILABLE'};
  } finally {clearTimeout(timer);}
}
function sanitizeMatches(data, textLength) {
  if (!data || !Array.isArray(data.matches)) throw new Error('INVALID_RESPONSE');
  return data.matches.filter(m => m && Number.isInteger(m.offset) && Number.isInteger(m.length) && m.offset >= 0 && m.length >= 0 && m.offset + m.length <= textLength).map(m => ({
    offset: m.offset, length: m.length, message: String(m.message || 'Revise este trecho.').slice(0, 1000),
    shortMessage: String(m.shortMessage || '').slice(0, 120),
    replacements: (Array.isArray(m.replacements) ? m.replacements : []).slice(0, 8).map(r => ({value: String(r.value || '').slice(0, 1000)})),
    rule: {id: String(m.rule && m.rule.id || ''), issueType: String(m.rule && m.rule.issueType || ''), description: String(m.rule && m.rule.description || '').slice(0, 300),
      category: {id: String(m.rule && m.rule.category && m.rule.category.id || '').slice(0, 80)}}
  }));
}
async function check(message, fetchFn = fetch) {
  const invalid = validateRequest(message);
  if (invalid) return {ok: false, error: invalid};
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 25000);
  try {
    const body = new URLSearchParams({text: message.text, language: message.language});
    const response = await fetchFn(ENDPOINT, {method: 'POST', body, headers: {'Content-Type': 'application/x-www-form-urlencoded'}, signal: controller.signal, credentials: 'omit', redirect: 'error', cache: 'no-store'});
    const data = await readJSON(response);
    if (!response.ok) return {ok: false, error: data && data.error === 'ENGINE_STARTING' ? 'ENGINE_STARTING' : 'SERVER_ERROR'};
    return {ok: true, matches: sanitizeMatches(data, message.text.length)};
  } catch (error) {
    return {ok: false, error: error.name === 'AbortError' ? 'TIMEOUT' : error.message === 'INVALID_RESPONSE' ? 'INVALID_RESPONSE' : 'BACKEND_UNAVAILABLE'};
  } finally { clearTimeout(timer); }
}
if (typeof chrome !== 'undefined' && chrome.runtime && chrome.runtime.onMessage) {
  chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
    if (sender.id !== chrome.runtime.id || !message) return false;
    if (message.type === 'artt-cancel-rewrite') {
      if (typeof message.requestToken === 'string') pendingRewrites.get(message.requestToken)?.abort();
      return false;
    }
    if (!['artt-check','artt-rewrite','artt-ai-status'].includes(message.type)) return false;
    (async () => {
      if (message.automatic === true) {
        const saved = await chrome.storage.local.get(['enabled', 'pausedSites']);
        let pageHost = null;
        try { pageHost = new URL(sender.tab && sender.tab.url || '').hostname; } catch (_) {}
        if (saved.enabled === false || (Array.isArray(saved.pausedSites) ? saved.pausedSites : []).includes(pageHost)) return {ok: false, error: 'PAUSED'};
      }
      if (message.type === 'artt-ai-status') return aiStatus();
      if (message.type !== 'artt-rewrite') return check(message);
      const token = typeof message.requestToken === 'string' && /^[a-f0-9]{32}$/.test(message.requestToken) ? message.requestToken : null;
      const controller = new AbortController();
      if (token) pendingRewrites.set(token, controller);
      try { return await rewrite(message, fetch, controller); }
      finally { if (token) pendingRewrites.delete(token); }
    })().then(sendResponse).catch(() => sendResponse({ok:false,error:'BACKEND_UNAVAILABLE'}));
    return true;
  });
  chrome.runtime.onInstalled.addListener(async () => {
    const stored = await chrome.storage.local.get(['enabled', 'language', 'dictionary', 'pausedSites']);
    const defaults = {enabled: true, language: 'pt-BR', dictionary: [], pausedSites: []};
    for (const key of Object.keys(stored)) delete defaults[key];
    if (Object.keys(defaults).length) await chrome.storage.local.set(defaults);
  });
}
if (typeof module !== 'undefined' && module.exports) module.exports = {ENDPOINT, REWRITE_ENDPOINT, HEALTH_ENDPOINT, MAX_TEXT, MAX_REWRITE_TEXT, validateRequest, validateRewriteRequest, sanitizeMatches, check, rewrite, aiStatus};
