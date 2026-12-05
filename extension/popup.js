'use strict';
const U = globalThis.arttText, M = globalThis.arttMessages;
const $ = id => document.getElementById(id);
let settings = {enabled:true,language:'pt-BR',dictionary:[],pausedSites:[],theme:'auto'};
let hostname = null;
// Review: the text the listed findings belong to, and a counter that outdates older answers.
let reviewSnapshot = '', reviewMatches = [], generation = 0, reviewing = false, autoTimer = null, pingTimer = null;
// AI improvement: the same idea, plus the text waiting for the "send to the API service?" answer.
let rewriteGeneration = 0, rewriteSnapshot = null, rewriteSuggestion = null, activeRewriteToken = null, rewriting = false, remotePending = null;
// How the engine says the optional AI is set up.
let ai = {ok:false};
function applyTheme(){if(settings.theme==='light'||settings.theme==='dark')document.documentElement.dataset.theme=settings.theme;else delete document.documentElement.dataset.theme;}
function text(parent,tag,value,className) {const el=document.createElement(tag);el.textContent=value;if(className)el.className=className;parent.append(el);return el;}
function status(value,error=false) {$('review-status').textContent=value;$('review-status').className=error?'error':'';}
function updateCounter() {$('char-count').textContent=$('review-text').value.length.toLocaleString('pt-BR')+' / 20.000';}
function updateBusy() {
  document.body.classList.toggle('busy',reviewing||rewriting);
  $('check-button').disabled=reviewing;$('rewrite-button').disabled=rewriting;
}
async function ask(message) {
  try {return await chrome.runtime.sendMessage(message);}
  catch (_) {return {ok:false,error:'BACKEND_UNAVAILABLE'};}
}
function summary(count) {
  return count?`${count} sugest${count===1?'ão':'ões'}. Clique para aplicar uma alteração.`:'Nenhuma sugestão encontrada nesta revisão.';
}
function setConnection(result) {
  const ready=result&&result.ok,starting=result&&result.error==='ENGINE_STARTING';
  $('connection').className='connection'+(ready?' ready':starting?'':' error');
  $('connection-text').textContent=ready?'Motor local conectado':M.checkError(result&&result.error);
}
function renderAI() {
  const remote=ai.ok&&ai.remote&&ai.host?ai.host:null;
  $('mode-label').textContent=remote?'LOCAL + API':'LOCAL';
  $('mode-label').title=remote?`A revisão roda no seu computador. A IA opcional envia o texto a ${remote} quando você confirma.`:'Tudo roda no seu computador.';
  $('ai-note').textContent=!ai.ok||ai.starting?'Opcional · até 4.000 caracteres'
    :!ai.configured?(ai.keyMissing?'IA por API sem chave · abra Configurar-IA-API.command':'IA não ativada · use Instalar-IA.command')
    :remote?`Opcional · envia o texto a ${remote} · até 4.000 caracteres`:'Opcional · modelo local · até 4.000 caracteres';
  $('privacy-note').textContent=remote
    ?`A revisão roda no seu computador (127.0.0.1:8081). A IA por API envia o texto a ${remote} só quando você confirma.`
    :'A revisão roda no seu computador (127.0.0.1:8081). A IA opcional, quando instalada, também é local.';
}
async function refreshAI() {
  const answer=await ask({type:'artt-ai-status'});
  ai=answer&&typeof answer==='object'?answer:{ok:false,error:'BACKEND_UNAVAILABLE'};
  renderAI();
  return ai;
}
async function ping() {
  clearTimeout(pingTimer);$('retry').disabled=true;
  const result=await ask({type:'artt-check',text:'Este é um teste.',language:settings.language});
  setConnection(result);$('retry').disabled=false;
  // The engine answers "starting" for a few seconds after login.
  if(result&&result.error==='ENGINE_STARTING')pingTimer=setTimeout(ping,2000);
  await refreshAI();
}
function updateSite() {
  $('site-name').textContent=hostname||'Sem site editável nesta aba';
  $('pause-site').disabled=!hostname;
  $('pause-site').textContent=settings.pausedSites.includes(hostname)?'Retomar neste site':'Pausar neste site';
}
// Drops the listed findings and any answer still on its way.
function invalidateReview() {
  generation++;reviewing=false;reviewMatches=[];clearTimeout(autoTimer);$('results').replaceChildren();updateBusy();
}
function discardRewrite() {
  if (activeRewriteToken) chrome.runtime.sendMessage({type:'artt-cancel-rewrite',requestToken:activeRewriteToken}).catch(()=>{});
  activeRewriteToken=null;rewriteGeneration++;rewriteSnapshot=null;rewriteSuggestion=null;remotePending=null;rewriting=false;
  $('rewrite-preview').hidden=true;$('remote-confirm').hidden=true;updateBusy();
}
async function improve() {
  discardRewrite();
  const snapshot=$('review-text').value,ownGeneration=rewriteGeneration;
  if (!snapshot.trim() || snapshot.length>4000) {status(M.aiError('INVALID_TEXT'),true);return;}
  rewriting=true;updateBusy();status('Consultando a configuração da IA…');
  const current=await refreshAI();
  if (ownGeneration!==rewriteGeneration) return;
  rewriting=false;updateBusy();
  if (!current.ok) {status(M.aiError(current.error),true);return;}
  if (current.starting) {status(M.aiError('ENGINE_STARTING'),true);return;}
  if (!current.configured) {status(M.aiError(current.keyMissing?'AI_KEY_MISSING':'AI_NOT_CONFIGURED'),true);return;}
  if (current.remote) askRemote(snapshot,current.host); else sendRewrite(snapshot,null);
}
// Nothing goes to an API service before this question is answered, every time.
function askRemote(snapshot,remoteHost) {
  remotePending={snapshot,host:remoteHost};
  $('remote-confirm-title').textContent=`Enviar este texto para ${remoteHost}?`;
  $('remote-confirm-text').textContent=`O texto inteiro do revisor (${snapshot.length.toLocaleString('pt-BR')} caracteres) sai do seu computador e vai para o serviço de IA que você configurou. Nada mais é enviado.`;
  $('remote-send').textContent=`Enviar para ${remoteHost}`;
  $('remote-confirm').hidden=false;status('');$('remote-send').focus();
}
async function sendRewrite(snapshot,remoteHost) {
  const language=settings.language,ownGeneration=++rewriteGeneration;
  remotePending=null;$('remote-confirm').hidden=true;
  rewriting=true;updateBusy();
  status(remoteHost?`Consultando ${remoteHost}…`:'Melhorando com IA local… A primeira resposta pode levar alguns segundos.');
  const requestToken=M.newToken();activeRewriteToken=requestToken;
  const message={type:'artt-rewrite',text:snapshot,language,requestToken};
  if (remoteHost) {message.remote=true;message.remoteHost=remoteHost;}
  const result=await ask(message);
  if (ownGeneration!==rewriteGeneration) return;
  activeRewriteToken=null;rewriting=false;updateBusy();
  if (result && result.error==='REMOTE_CONSENT_REQUIRED' && result.host) {askRemote(snapshot,result.host);return;}
  if (!result || !result.ok) {status(M.aiError(result && result.error,remoteHost),true);return;}
  if (typeof result.text!=='string' || !result.text.trim() || result.text.length>4000) {status(M.aiError('INVALID_RESPONSE'),true);return;}
  if (result.unchanged || result.text===snapshot) {status(M.NOTHING_TO_IMPROVE);return;}
  rewriteSnapshot=snapshot;rewriteSuggestion=result.text;
  $('rewrite-original').value=snapshot;$('rewrite-suggestion').value=result.text;$('rewrite-preview').hidden=false;
  status('Prévia pronta. Confira a sugestão antes de aplicar.');
}
async function addWord(match) {
  const word=U.normalizeWord(reviewSnapshot.slice(match.offset,match.offset+match.length));
  const saved=await chrome.storage.local.get('dictionary');
  const dictionary=U.cleanDictionary([...(Array.isArray(saved.dictionary)?saved.dictionary:[]),word]);
  if (!dictionary.includes(word)) {status('Esta palavra não pôde ser adicionada: o dicionário aceita palavras únicas de até 60 letras, no máximo 5.000.',true);return;}
  settings.dictionary=dictionary;
  await chrome.storage.local.set({dictionary});
  $('dictionary').value=dictionary.join('\n');
  await review();
}
function renderMatches(animate=true) {
  $('results').replaceChildren();$('results').classList.toggle('still',!animate);
  if (!reviewMatches.length) {
    const ok=document.createElement('article');ok.className='result ok';ok.textContent='Tudo certo. Nada para corrigir.';$('results').append(ok);
    return;
  }
  for(const match of reviewMatches) {
    const panel=document.createElement('article');panel.className='result';panel.style.setProperty('--i',Math.min($('results').children.length,8));
    text(panel,'div',U.issueLabel(match),'result-label');
    text(panel,'div',reviewSnapshot.slice(match.offset,match.offset+match.length) || 'Ponto de inserção','result-word');
    text(panel,'p',match.message,'result-message');
    const replacements=document.createElement('div');replacements.className='replacements';panel.append(replacements);
    for(const replacement of match.replacements) {
      const button=text(replacements,'button',replacement.value||'(remover)','replacement');button.type='button';
      button.onclick=()=>{
        const result=U.replaceChecked($('review-text').value,reviewSnapshot,match.offset,match.length,replacement.value);
        if(result===null){status('O texto mudou. Faça uma nova revisão antes de aplicar.',true);return;}
        discardRewrite();
        $('review-text').value=result;updateCounter();
        $('review-text').focus();$('review-text').setSelectionRange(match.offset,match.offset+replacement.value.length);
        // The other findings of this scan stay in place; the recheck below confirms them.
        reviewMatches=U.matchesAfterEdit(reviewMatches,match,replacement.value);reviewSnapshot=result;
        renderMatches(false);status(summary(reviewMatches.length));
        review({quiet:true});
      };
    }
    if(!match.replacements.length)text(panel,'p','Revise este trecho manualmente.','result-message');
    if(match.rule.issueType==='misspelling') {
      const button=text(panel,'button','Adicionar ao meu dicionário','add-word');button.type='button';button.onclick=()=>addWord(match);
    }
    $('results').append(panel);
  }
}
// quiet: keep the list on screen while the engine confirms it. reveal: scroll to the result.
async function review(options={}) {
  const quiet=options.quiet===true,snapshot=$('review-text').value,ownGeneration=++generation;
  clearTimeout(autoTimer);
  if(!quiet){reviewMatches=[];$('results').replaceChildren();}
  if(!snapshot.trim()){reviewing=false;updateBusy();status('Digite ou cole um texto para começar.');return;}
  if(snapshot.length>20000){reviewing=false;updateBusy();status(M.checkError('INVALID_TEXT'),true);return;}
  reviewing=true;updateBusy();if(!quiet)status('Revisando no seu computador…');
  const result=await ask({type:'artt-check',text:snapshot,language:settings.language});
  if(ownGeneration!==generation||snapshot!==$('review-text').value)return;
  reviewing=false;updateBusy();setConnection(result);
  if(!result||!result.ok){reviewMatches=[];$('results').replaceChildren();status(M.checkError(result&&result.error),true);return;}
  reviewSnapshot=snapshot;
  const dictionary=new Set(settings.dictionary.map(U.normalizeWord));
  const found=result.matches.filter(match=>!U.shouldIgnore(match,snapshot,dictionary));
  status(summary(found.length));
  if(quiet&&JSON.stringify(found)===JSON.stringify(reviewMatches))return;
  reviewMatches=found;renderMatches(!quiet);
  if(options.reveal===true)$('review-status').scrollIntoView({block:'nearest'});
}
$('review-text').addEventListener('input',()=>{discardRewrite();invalidateReview();updateCounter();
  if(!$('review-text').value.trim()){status('Digite ou cole um texto para começar.');return;}
  status('Revisando em instantes…');autoTimer=setTimeout(review,600);});
$('review-text').addEventListener('keydown',event=>{if((event.metaKey||event.ctrlKey)&&event.key==='Enter'){event.preventDefault();review({reveal:true});}});
$('copy-button').onclick=async()=>{
  const value=$('review-text').value;if(!value){status('Não há texto para copiar.',true);return;}
  try{await navigator.clipboard.writeText(value);$('copy-button').textContent='Copiado ✓';status('Texto copiado.');}
  catch(_){$('review-text').select();status('Não foi possível copiar sozinho. O texto foi selecionado; use ⌘C.',true);}
  setTimeout(()=>{$('copy-button').textContent='Copiar';},1500);
};
$('check-button').onclick=()=>review({reveal:true});
$('rewrite-button').onclick=improve;
$('rewrite-cancel').onclick=()=>{discardRewrite();status('Sugestão de IA descartada.');};
$('rewrite-apply').onclick=()=>{
  if (rewriteSnapshot===null || $('review-text').value!==rewriteSnapshot) {discardRewrite();status('O texto mudou. Peça uma nova sugestão.',true);return;}
  const suggestion=rewriteSuggestion;
  discardRewrite();invalidateReview();
  $('review-text').value=suggestion;updateCounter();
  review();
};
$('remote-send').onclick=()=>{
  const pending=remotePending;
  if (!pending || $('review-text').value!==pending.snapshot) {discardRewrite();status('O texto mudou. Peça uma nova sugestão.',true);return;}
  sendRewrite(pending.snapshot,pending.host);
};
$('remote-cancel').onclick=()=>{discardRewrite();status('Envio cancelado. Nada saiu do seu computador.');};
$('retry').onclick=ping;
$('theme').onchange=async()=>{settings.theme=$('theme').value;applyTheme();await chrome.storage.local.set({theme:settings.theme});};
$('language').onchange=async()=>{
  discardRewrite();invalidateReview();settings.language=$('language').value;await chrome.storage.local.set({language:settings.language});
  if($('review-text').value.trim())review();else status('Idioma alterado.');
};
$('enabled').onchange=async()=>{settings.enabled=$('enabled').checked;await chrome.storage.local.set({enabled:settings.enabled});};
$('pause-site').onclick=async()=>{
  if(!hostname)return;
  const saved=await chrome.storage.local.get('pausedSites');
  const existing=Array.isArray(saved.pausedSites)?saved.pausedSites:[];
  settings.pausedSites=existing.includes(hostname)?existing.filter(site=>site!==hostname):[...existing,hostname];
  await chrome.storage.local.set({pausedSites:settings.pausedSites});updateSite();
};
$('save-dictionary').onclick=async()=>{
  const typed=$('dictionary').value.split(/\r?\n/).map(U.normalizeWord).filter(Boolean);
  settings.dictionary=U.cleanDictionary(typed);
  await chrome.storage.local.set({dictionary:settings.dictionary});$('dictionary').value=settings.dictionary.join('\n');
  const dropped=new Set(typed).size-settings.dictionary.length;
  $('dictionary-status').textContent=dropped>0?`Dicionário salvo. ${dropped} entrada${dropped===1?' ficou':'s ficaram'} de fora (palavras únicas de até 60 letras).`:'Dicionário salvo';
  invalidateReview();
  if($('review-text').value.trim())review();else status('Dicionário atualizado.');
};
(async()=>{
  settings={...settings,...await chrome.storage.local.get(Object.keys(settings))};
  settings.dictionary=U.cleanDictionary(settings.dictionary);
  settings.pausedSites=Array.isArray(settings.pausedSites)?settings.pausedSites:[];
  $('enabled').checked=settings.enabled;$('theme').value=settings.theme;applyTheme();$('language').value=settings.language;$('dictionary').value=settings.dictionary.join('\n');
  try {
    const [tab]=await chrome.tabs.query({active:true,currentWindow:true});
    if(tab&&tab.url&&/^https?:/.test(tab.url))hostname=new URL(tab.url).hostname;
  } catch (_) {}
  updateSite();updateCounter();renderAI();$('review-text').focus();await ping();
})();
