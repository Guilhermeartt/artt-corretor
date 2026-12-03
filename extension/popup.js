'use strict';
const U = globalThis.arttText;
const $ = id => document.getElementById(id);
const newRewriteToken = () => Array.from(crypto.getRandomValues(new Uint8Array(16)), byte => byte.toString(16).padStart(2,'0')).join('');
let settings = {enabled:true,language:'pt-BR',dictionary:[],pausedSites:[],theme:'auto'};
function applyTheme(){if(settings.theme==='light'||settings.theme==='dark')document.documentElement.dataset.theme=settings.theme;else delete document.documentElement.dataset.theme;}
let hostname = null, reviewSnapshot = '', generation = 0;
let rewriteGeneration = 0, rewriteSnapshot = null, rewriteSuggestion = null, activeRewriteToken = null;
const ERRORS = {
  BACKEND_UNAVAILABLE:'Inicie o motor local com Iniciar-Motor.command do pacote artt. A extensão precisa dele para revisar.',
  TIMEOUT:'O motor local demorou para responder. Tente novamente.',
  SERVER_ERROR:'O motor local retornou um erro. Reinicie o motor local.',
  INVALID_RESPONSE:'O motor local enviou uma resposta inválida.',
  INVALID_TEXT:'Digite um texto de até 20.000 caracteres.',
  INVALID_LANGUAGE:'Selecione Português · Brasil ou Português · Portugal.',
  AI_UNAVAILABLE:'A IA local está indisponível. Inicie o Ollama e o modelo configurado; a revisão normal continua disponível.',
  AI_BUSY:'A IA local está ocupada. Tente novamente em instantes.',
  AI_INVALID_TEXT:'A IA aceita de 1 a 4.000 caracteres.',
  AI_TIMEOUT:'A IA local demorou para responder. Tente novamente.',
  UNSAFE_REWRITE:'A IA não propôs uma correção segura; texto original preservado.'
};
function discardRewrite() {
  if (activeRewriteToken) chrome.runtime.sendMessage({type:'artt-cancel-rewrite',requestToken:activeRewriteToken}).catch(()=>{});
  activeRewriteToken=null; rewriteGeneration++; rewriteSnapshot=null; rewriteSuggestion=null;
  $('rewrite-preview').hidden=true; $('rewrite-button').disabled=false;
}
async function improve() {
  discardRewrite();
  const snapshot=$('review-text').value, language=settings.language, ownGeneration=rewriteGeneration;
  if (!snapshot.trim() || snapshot.length>4000) {status(ERRORS.AI_INVALID_TEXT,true);return;}
  $('rewrite-button').disabled=true;document.body.classList.add('busy');status('Melhorando com IA local…');
  const requestToken=newRewriteToken();activeRewriteToken=requestToken;
  let result;
  try {result=await chrome.runtime.sendMessage({type:'artt-rewrite',text:snapshot,language,requestToken});}
  catch (_) {result={ok:false,error:'BACKEND_UNAVAILABLE'};}
  if (ownGeneration!==rewriteGeneration || snapshot!==$('review-text').value || language!==settings.language) return;
  activeRewriteToken=null;document.body.classList.remove('busy');
  $('rewrite-button').disabled=false;
  if (!result || !result.ok) {status(ERRORS[result && result.error] || (result && result.error==='TIMEOUT' ? ERRORS.AI_TIMEOUT : 'Não foi possível melhorar com IA local.'),true);return;}
  if (typeof result.text!=='string' || !result.text.trim() || result.text.length>4000) {status(ERRORS.INVALID_RESPONSE,true);return;}
  rewriteSnapshot=snapshot;rewriteSuggestion=result.text;
  $('rewrite-original').value=snapshot;$('rewrite-suggestion').value=result.text;$('rewrite-preview').hidden=false;
  status('Prévia pronta. Confira a sugestão antes de aplicar.');
}
function text(parent,tag,value,className) {const el=document.createElement(tag);el.textContent=value;if(className)el.className=className;parent.append(el);return el;}
function updateCounter() {$('char-count').textContent=$('review-text').value.length.toLocaleString('pt-BR')+' / 20.000';}
async function sendCheck(value) {
  try {return await chrome.runtime.sendMessage({type:'artt-check',text:value,language:settings.language});}
  catch (_) {return {ok:false,error:'BACKEND_UNAVAILABLE'};}
}
function setConnection(result) {
  $('connection').className='connection '+(result && result.ok?'ready':'error');
  $('connection-text').textContent=result && result.ok?'Motor local conectado':ERRORS[result && result.error]||'Motor local indisponível. Inicie o motor local artt.';
}
async function ping() {$('retry').disabled=true;setConnection(await sendCheck('Este é um teste.'));$('retry').disabled=false;}
function updateSite() {
  $('site-name').textContent=hostname||'Sem site editável nesta aba';
  $('pause-site').disabled=!hostname;
  $('pause-site').textContent=settings.pausedSites.includes(hostname)?'Retomar neste site':'Pausar neste site';
}
function status(value,error=false) {$('review-status').textContent=value;$('review-status').className=error?'error':'';}
async function addWord(match) {
  const word=U.normalizeWord(reviewSnapshot.slice(match.offset,match.offset+match.length));
  const saved=await chrome.storage.local.get('dictionary');
  settings.dictionary=[...new Set([...(saved.dictionary||[]),word])];
  await chrome.storage.local.set({dictionary:settings.dictionary});
  $('dictionary').value=settings.dictionary.join('\n');
  await review();
}
function renderMatches(matches) {
  $('results').replaceChildren();
  if (!matches.length) {
    const ok=document.createElement('article');ok.className='result ok';ok.textContent='Tudo certo. Nada para corrigir.';$('results').append(ok);
    return;
  }
  for(const match of matches) {
    const panel=document.createElement('article');panel.className='result';panel.style.setProperty('--i',Math.min($('results').children.length,8));
    text(panel,'div',U.issueLabel(match),'result-label');
    text(panel,'div',reviewSnapshot.slice(match.offset,match.offset+match.length) || 'Ponto de inserção','result-word');
    text(panel,'p',match.message,'result-message');
    const replacements=document.createElement('div');replacements.className='replacements';panel.append(replacements);
    for(const replacement of match.replacements) {
      const button=text(replacements,'button',replacement.value||'(remover)','replacement');button.type='button';
      button.onclick=async()=>{
        const result=U.replaceChecked($('review-text').value,reviewSnapshot,match.offset,match.length,replacement.value);
        if(result===null){status('O texto mudou. Faça uma nova revisão antes de aplicar.',true);return;}
        $('review-text').value=result;updateCounter();
        $('review-text').focus();$('review-text').setSelectionRange(match.offset,match.offset+replacement.value.length);
        await review();
      };
    }
    if(!match.replacements.length)text(panel,'p','Revise este trecho manualmente.','result-message');
    if(match.rule.issueType==='misspelling') {
      const button=text(panel,'button','Adicionar ao meu dicionário','add-word');button.type='button';button.onclick=()=>addWord(match);
    }
    $('results').append(panel);
  }
}
async function review() {
  const snapshot=$('review-text').value,ownGeneration=++generation;
  $('results').replaceChildren();
  if(!snapshot.trim()){status('Digite ou cole um texto para começar.');return;}
  if(snapshot.length>20000){status(ERRORS.INVALID_TEXT,true);return;}
  $('check-button').disabled=true;document.body.classList.add('busy');status('Revisando no seu computador…');
  const result=await sendCheck(snapshot);
  if(ownGeneration!==generation||snapshot!==$('review-text').value)return;
  $('check-button').disabled=false;document.body.classList.remove('busy');setConnection(result);
  if(!result||!result.ok){status(ERRORS[result&&result.error]||'Não foi possível revisar.',true);return;}
  reviewSnapshot=snapshot;
  const dictionary=new Set(settings.dictionary.map(U.normalizeWord));
  const matches=result.matches.filter(match=>!U.shouldIgnore(match,snapshot,dictionary));
  status(matches.length?`${matches.length} sugest${matches.length===1?'ão':'ões'}. Clique para aplicar uma alteração.`:'Nenhuma sugestão encontrada nesta revisão.');
  renderMatches(matches);
}
let autoTimer=null;
$('review-text').addEventListener('input',()=>{discardRewrite();generation++;$('check-button').disabled=false;document.body.classList.remove('busy');updateCounter();$('results').replaceChildren();clearTimeout(autoTimer);
  if(!$('review-text').value.trim()){status('Digite ou cole um texto para começar.');return;}
  status('Revisando em instantes…');autoTimer=setTimeout(review,900);});
$('review-text').addEventListener('keydown',event=>{if((event.metaKey||event.ctrlKey)&&event.key==='Enter'){event.preventDefault();clearTimeout(autoTimer);review();}});
$('copy-button').onclick=async()=>{
  const value=$('review-text').value;if(!value){status('Não há texto para copiar.',true);return;}
  try{await navigator.clipboard.writeText(value);$('copy-button').textContent='Copiado ✓';status('Texto copiado.');}
  catch(_){$('review-text').select();status('Não foi possível copiar sozinho. O texto foi selecionado; use ⌘C.',true);}
  setTimeout(()=>{$('copy-button').textContent='Copiar';},1500);
};
$('check-button').onclick=review;
$('rewrite-button').onclick=improve;
$('rewrite-cancel').onclick=()=>{discardRewrite();status('Sugestão de IA descartada.');};
$('rewrite-apply').onclick=()=>{
  if (rewriteSnapshot===null || $('review-text').value!==rewriteSnapshot) {discardRewrite();status('O texto mudou. Solicite uma nova sugestão.',true);return;}
  $('review-text').value=rewriteSuggestion;discardRewrite();updateCounter();generation++;$('results').replaceChildren();status('Sugestão de IA aplicada no revisor. Confira o texto antes de copiar.');
};
$('retry').onclick=ping;
$('theme').onchange=async()=>{settings.theme=$('theme').value;applyTheme();await chrome.storage.local.set({theme:settings.theme});};
$('language').onchange=async()=>{discardRewrite();settings.language=$('language').value;await chrome.storage.local.set({language:settings.language});generation++;$('check-button').disabled=false;document.body.classList.remove('busy');$('results').replaceChildren();status('Idioma alterado. Faça uma nova revisão.');};
$('enabled').onchange=async()=>{settings.enabled=$('enabled').checked;await chrome.storage.local.set({enabled:settings.enabled});};
$('pause-site').onclick=async()=>{
  if(!hostname)return;
  const saved=await chrome.storage.local.get('pausedSites');
  const existing=saved.pausedSites||[];
  settings.pausedSites=existing.includes(hostname)?existing.filter(site=>site!==hostname):[...existing,hostname];
  await chrome.storage.local.set({pausedSites:settings.pausedSites});updateSite();
};
$('save-dictionary').onclick=async()=>{
  settings.dictionary=[...new Set($('dictionary').value.split(/\r?\n/).map(U.normalizeWord).filter(Boolean))];
  await chrome.storage.local.set({dictionary:settings.dictionary});$('dictionary').value=settings.dictionary.join('\n');$('dictionary-status').textContent='Dicionário salvo';
  generation++;$('check-button').disabled=false;document.body.classList.remove('busy');$('results').replaceChildren();status('Dicionário atualizado. Faça uma nova revisão.');
};
(async()=>{
  settings={...settings,...await chrome.storage.local.get(Object.keys(settings))};
  $('enabled').checked=settings.enabled;$('theme').value=settings.theme;applyTheme();$('language').value=settings.language;$('dictionary').value=settings.dictionary.join('\n');
  try {
    const [tab]=await chrome.tabs.query({active:true,currentWindow:true});
    if(tab&&tab.url&&/^https?:/.test(tab.url))hostname=new URL(tab.url).hostname;
  } catch (_) {}
  updateSite();updateCounter();$('review-text').focus();await ping();
})();
