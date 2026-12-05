'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
const U=require('../text-utils.js');
const B=require('../background.js');
test('UTF-16 offsets preserve emoji and Portuguese diacritics',()=>{
  const original='Olá 👋, este texte.';
  assert.equal(U.replaceChecked(original,original,13,5,'texto'),'Olá 👋, este texto.');
});
test('stale snapshot never mutates edited text',()=>{
  assert.equal(U.replaceChecked('Este texto mudou.','Este texte.',5,5,'texto'),null);
  assert.equal(U.replaceChecked('texte','texte',-1,5,'texto'),null);
  assert.equal(U.replaceChecked('texte','texte',0,6,'texto'),null);
  assert.equal(U.replaceChecked('texte','texte',0,-1,'texto'),null);
});
test('zero-length suggestions insert punctuation at UTF-16 boundaries without removing text',()=>{
  const original='Olá 👋';
  assert.equal(U.replaceChecked(original,original,original.length,0,'!'),'Olá 👋!');
  assert.equal(U.replaceChecked(original,original,0,0,'“'),'“Olá 👋');
  assert.equal(U.replaceChecked(original,original,7,0,'!'),null,'out-of-range insertion is rejected');
  assert.equal(U.replaceChecked(original,original,5,0,'!'),null,'insertion cannot split an emoji surrogate pair');
  assert.equal(U.replaceChecked(original+'!',original,original.length,0,'!'),null,'stale insertion is rejected');
  const matches=B.sanitizeMatches({matches:[{offset:original.length,length:0,replacements:[{value:'!'}]},{offset:original.length+1,length:0}]},original.length);
  assert.equal(matches.length,1);assert.equal(matches[0].length,0);
});
test('dictionary suppresses spelling only, preserving grammatical warnings',()=>{
  const dictionary=new Set(['artt']);
  assert.equal(U.shouldIgnore({offset:0,length:4,rule:{issueType:'misspelling'}},'ARTT',dictionary),true);
  assert.equal(U.shouldIgnore({offset:0,length:4,rule:{issueType:'grammar'}},'ARTT',dictionary),false);
});
test('findings away from the edit stay on screen with shifted UTF-16 offsets',()=>{
  const old='Primeira frase. Segunda com erro. Terceira frase. Quarta com erro. Quinta frase.';
  const next='Primeira frase. Segunda com erro. Terceira frase. Quarta com texto errado. Quinta frase.';
  const distant={offset:old.indexOf('Primeira'),length:8,rule:{id:'A'}};
  const changed={offset:old.indexOf('erro',old.indexOf('Quarta')),length:4,rule:{id:'B'}};
  const carried=U.carryOver(old,next,[distant,changed]);
  assert.equal(carried.unchanged,false);
  assert.deepEqual(carried.matches,[distant],'the edited sentence waits for the engine');
  const longer=old+' Sexta frase. Sétima frase.';
  const inserted=U.carryOver(longer,longer.replace('Quarta','Quarta 👋'),[distant,{offset:longer.indexOf('Sétima'),length:6}]);
  assert.equal(inserted.matches.at(-1).offset,longer.indexOf('Sétima')+3);
});
test('sentences next to the edit are not carried over, and an unchanged text keeps everything',()=>{
  const old='Uma frase. Outra frase. Mais uma.';
  const next='Uma frase. Outra frase alterada. Mais uma.';
  const findings=[{offset:old.indexOf('Outra'),length:5},{offset:old.indexOf('Mais'),length:4}];
  assert.equal(U.carryOver(old,next,findings).matches.length,0,'neighbouring sentences need the engine again');
  const same=U.carryOver(old,old,findings);
  assert.equal(same.unchanged,true);assert.deepEqual(same.matches,findings);
});
test('punctuation category survives the service worker and is not hidden by the dictionary',()=>{
  const text='👋 Olá mundo';
  const [match]=B.sanitizeMatches({matches:[{offset:text.length,length:0,message:'Adicione ponto final.',replacements:[{value:'.'}],rule:{issueType:'grammar',category:{id:'PUNCTUATION'}}}]},text.length);
  assert.equal(match.offset,text.length);
  assert.equal(match.length,0);
  assert.equal(match.rule.category.id,'PUNCTUATION');
  assert.equal(U.issueLabel(match),'Pontuação');
  assert.equal(U.shouldIgnore(match,text,new Set(['olá'])),false);
  assert.equal(U.replaceChecked(text,text,match.offset,match.length,match.replacements[0].value),'👋 Olá mundo.');
  assert.equal(U.issueLabel({rule:{issueType:'typographical'}}),'Tipografia');
  assert.equal(U.issueLabel({rule:{issueType:'punctuation'}}),'Pontuação');
});
test('background rejects arbitrary endpoints, empty/oversized text, and unsupported locales',()=>{
  const good={type:'artt-check',text:'Olá',language:'pt-BR'};
  assert.equal(B.validateRequest(good),null);
  assert.equal(B.validateRequest({...good,text:' '}),'INVALID_TEXT');
  assert.equal(B.validateRequest({...good,text:'x'.repeat(20001)}),'INVALID_TEXT');
  assert.equal(B.validateRequest({...good,url:'https://example.com'}),'INVALID_REQUEST');
  assert.equal(B.validateRequest({...good,endpoint:'https://example.com'}),'INVALID_REQUEST');
  assert.equal(B.validateRequest({...good,language:'en-US'}),'INVALID_LANGUAGE');
});
test('check always posts URL-encoded text to fixed local endpoint',async()=>{
  let seen=null;
  const result=await B.check({type:'artt-check',text:'Olá & <teste>',language:'pt-PT'},async(url,init)=>{
    seen={url,init};return{ok:true,json:async()=>({matches:[]})};
  });
  assert.equal(result.ok,true);assert.equal(seen.url,'http://127.0.0.1:8081/v2/check');
  assert.equal(seen.init.body.get('text'),'Olá & <teste>');assert.equal(seen.init.credentials,'omit');assert.equal(seen.init.redirect,'error');
});
test('invalid requests cannot initiate network requests',async()=>{
  let called=false;
  const result=await B.check({type:'artt-check',text:'x'.repeat(20001),language:'pt-BR'},async()=>{called=true;});
  assert.equal(called,false);assert.equal(result.error,'INVALID_TEXT');
});
test('malformed match offsets are dropped and external URLs are not exposed',()=>{
  const result=B.sanitizeMatches({matches:[{offset:0,length:5,message:'Teste',replacements:[{value:'texto'}],rule:{issueType:'misspelling',urls:[{value:'https://remote.example'}]}},{offset:-1,length:1},{offset:3,length:9}]},5);
  assert.equal(result.length,1);assert.equal(result[0].rule.urls,undefined);
});
test('missing backend and invalid server body produce actionable errors',async()=>{
  const request={type:'artt-check',text:'Teste',language:'pt-BR'};
  assert.equal((await B.check(request,async()=>{throw new TypeError('fetch failed');})).error,'BACKEND_UNAVAILABLE');
  assert.equal((await B.check(request,async()=>({ok:false,status:503}))).error,'SERVER_ERROR');
  const invalid=await B.check(request,async()=>({ok:true,json:async()=>({wrong:[]})}));
  assert.equal(invalid.error,'INVALID_RESPONSE');
});
test('rewrite posts bounded UTF-16 text only to local endpoint and validates reply',async()=>{
  const request={type:'artt-rewrite',text:'Olá 👋',language:'pt-PT'};
  let seen;
  const result=await B.rewrite(request,async(url,init)=>{seen={url,init};return{ok:true,status:200,json:async()=>({text:'Olá, 👋!'})};});
  assert.deepEqual(result,{ok:true,text:'Olá, 👋!',remote:false,unchanged:false});
  assert.equal(seen.url,'http://127.0.0.1:8081/v1/rewrite');
  assert.deepEqual(JSON.parse(seen.init.body),{text:'Olá 👋',language:'pt-PT'},'no consent is sent unless the user gave it');
  assert.equal(seen.init.credentials,'omit');assert.equal(seen.init.redirect,'error');
  assert.equal(B.validateRewriteRequest({...request,text:'x'.repeat(4001)}),'INVALID_TEXT');
  assert.equal(B.validateRewriteRequest({...request,text:'x'.repeat(3999)+'👋'}),'INVALID_TEXT');
  assert.equal(B.validateRewriteRequest({...request,endpoint:'https://example.com'}),'INVALID_REQUEST');
  assert.equal(B.validateRewriteRequest({...request,language:'en-US'}),'INVALID_LANGUAGE');
  assert.equal((await B.rewrite(request,async()=>({ok:true,status:200,json:async()=>({text:42})}))).error,'INVALID_RESPONSE');
  const same=await B.rewrite(request,async()=>({ok:true,status:200,json:async()=>({text:'Olá 👋',unchanged:true,remote:false})}));
  assert.equal(same.unchanged,true);
});
test('text goes to an API service only with the confirmed host, and the engine can ask for it',async()=>{
  const request={type:'artt-rewrite',text:'Texto',language:'pt-BR'};
  let body;
  const reply=async(_url,init)=>{body=JSON.parse(init.body);return{ok:true,status:200,json:async()=>({text:'Texto.',remote:true})};};
  const sent=await B.rewrite({...request,remote:true,remoteHost:'api.openai.com'},reply);
  assert.deepEqual(body,{text:'Texto',language:'pt-BR',remote:true,remoteHost:'api.openai.com'});
  assert.equal(sent.remote,true);
  let called=false;
  for (const bad of [{remote:true},{remote:'true',remoteHost:'api.openai.com'},{remoteHost:'api.openai.com'},{remote:true,remoteHost:'https://api.openai.com/v1'},{remote:true,remoteHost:'a b'},{remote:false,remoteHost:'api.openai.com'}]) {
    assert.equal((await B.rewrite({...request,...bad},async()=>{called=true;})).error,'INVALID_REQUEST');
  }
  assert.equal(called,false,'a malformed consent never reaches the network');
  const needed=await B.rewrite(request,async()=>({ok:false,status:428,json:async()=>({error:'REMOTE_CONSENT_REQUIRED',aiHost:'api.openai.com'})}));
  assert.deepEqual(needed,{ok:false,error:'REMOTE_CONSENT_REQUIRED',host:'api.openai.com'});
  const odd=await B.rewrite(request,async()=>({ok:false,status:428,json:async()=>({error:'REMOTE_CONSENT_REQUIRED',aiHost:'<script>'})}));
  assert.equal(odd.host,null,'a host that does not look like one is never shown');
});
test('AI failures keep the code the engine gave and are isolated from normal checking',async()=>{
  const request={type:'artt-rewrite',text:'Texto',language:'pt-BR'};
  for (const [status,error] of [[503,'AI_UNAVAILABLE'],[429,'AI_LIMIT'],[504,'TIMEOUT'],[500,'SERVER_ERROR']]) {
    assert.deepEqual(await B.rewrite(request,async()=>({ok:false,status})),{ok:false,error});
  }
  for (const [status,error] of [[503,'AI_KEY_MISSING'],[503,'AI_KEY_REJECTED'],[429,'AI_PROVIDER_LIMIT'],[503,'AI_REQUEST_REJECTED'],[503,'AI_NETWORK'],[409,'SUPERSEDED'],[503,'ENGINE_STARTING'],[503,'ENGINE_UNAVAILABLE']]) {
    assert.deepEqual(await B.rewrite(request,async()=>({ok:false,status,json:async()=>({error})})),{ok:false,error});
  }
  const check=await B.check({type:'artt-check',text:'Texto',language:'pt-BR'},async()=>({ok:true,json:async()=>({matches:[]})}));
  assert.equal(check.ok,true);
});
test('unsafe rewrite is returned as a failure without exposing replacement text',async()=>{
  const request={type:'artt-rewrite',text:'agora quando eu escrevoauqi sera que ele corrige',language:'pt-BR'};
  const result=await B.rewrite(request,async()=>({ok:false,status:422,json:async()=>({error:'UNSAFE_REWRITE',text:'vazou'})}));
  assert.deepEqual(result,{ok:false,error:'UNSAFE_REWRITE'});
  const unknown=await B.rewrite(request,async()=>({ok:false,status:422,json:async()=>({error:'SOMETHING_ELSE'})}));
  assert.deepEqual(unknown,{ok:false,error:'SERVER_ERROR'});
});
test('the engine says where the optional AI would send a text',async()=>{
  const health=payload=>async(url,init)=>{assert.equal(url,'http://127.0.0.1:8081/v1/health');assert.equal(init.credentials,'omit');return{ok:true,status:200,json:async()=>payload};};
  assert.deepEqual(await B.aiStatus(health({status:'ok',aiConfigured:true,aiModel:'qwen3:4b',aiProvider:'local',aiRemote:false})),
    {ok:true,starting:false,configured:true,remote:false,host:null,keyMissing:false});
  assert.deepEqual(await B.aiStatus(health({status:'ok',aiConfigured:true,aiProvider:'api',aiRemote:true,aiHost:'api.openai.com'})),
    {ok:true,starting:false,configured:true,remote:true,host:'api.openai.com',keyMissing:false});
  const noKey=await B.aiStatus(health({status:'ok',aiConfigured:false,aiRemote:true,aiHost:'api.openai.com',aiKeyMissing:true}));
  assert.equal(noKey.configured,false);assert.equal(noKey.keyMissing,true);
  const oddHost=await B.aiStatus(health({status:'ok',aiConfigured:true,aiRemote:true,aiHost:'evil host/'}));
  assert.equal(oddHost.configured,false,'an API service without a readable host is treated as not configured');
  assert.equal((await B.aiStatus(health({status:'ok',aiConfigured:false}))).configured,false);
  const starting=await B.aiStatus(async()=>({ok:false,status:503,json:async()=>({status:'starting'})}));
  assert.equal(starting.starting,true);
  assert.equal((await B.aiStatus(async()=>{throw new TypeError('fetch failed');})).error,'BACKEND_UNAVAILABLE');
});
test('a starting engine is told apart from a broken one',async()=>{
  const request={type:'artt-check',text:'Teste',language:'pt-BR'};
  assert.equal((await B.check(request,async()=>({ok:false,status:503,json:async()=>({error:'ENGINE_STARTING'})}))).error,'ENGINE_STARTING');
  assert.equal((await B.check(request,async()=>({ok:false,status:503,json:async()=>({error:'ENGINE_UNAVAILABLE'})}))).error,'SERVER_ERROR');
});
test('rewrite request can be aborted when the editor snapshot changes',async()=>{
  const controller=new AbortController();
  const pending=B.rewrite({type:'artt-rewrite',text:'Texto',language:'pt-BR'},(_url,init)=>new Promise((_resolve,reject)=>{
    init.signal.addEventListener('abort',()=>reject(Object.assign(new Error('aborted'),{name:'AbortError'})),{once:true});
  }),controller);
  controller.abort();
  assert.equal((await pending).error,'TIMEOUT');
});
function textNode(value) {return {nodeType:3,nodeValue:value};}
function element(tag,children=[]) {return {nodeType:1,tagName:tag,childNodes:children,isContentEditable:true,matches:()=>false,closest:()=>null,querySelector:()=>null,querySelectorAll:()=>[],getAttribute:()=>null,hasAttribute:()=>false};}
test('DOM mapping retains inline nodes and synthesizes block boundaries',()=>{
  const first=textNode('Olá 👋 '),word=textNode('texte'),last=textNode(' fim.');
  const editor=element('DIV',[element('P',[first,element('STRONG',[word]),last]),element('P',[textNode('Próxima linha.')])]);
  const snapshot=U.readEditor(editor);
  assert.equal(snapshot.text,'Olá 👋 texte fim.\nPróxima linha.');
  assert.equal(snapshot.segments.find(s=>s.node===word).start,7);
  const fakeDocument={createRange:()=>({setStart(node,offset){this.start={node,offset};},setEnd(node,offset){this.end={node,offset};}})};
  const range=U.rangeFor(snapshot,7,5,fakeDocument);
  assert.equal(range.start.node,word);assert.equal(range.start.offset,0);
  assert.equal(range.end.node,word);assert.equal(range.end.offset,5);
  assert.equal(U.rangeFor(snapshot,12,8,fakeDocument),null,'structural newlines cannot be rewritten');
});
test('contenteditable insertions create a collapsed range at start, inline boundary, and end',()=>{
  const first=textNode('Olá 👋'),last=textNode(' fim');
  const snapshot=U.readEditor(element('DIV',[element('STRONG',[first]),last]));
  const doc={createRange:()=>({setStart(node,offset){this.start={node,offset};},setEnd(node,offset){this.end={node,offset};}})};
  for (const offset of [0,first.nodeValue.length,snapshot.text.length]) {
    const range=U.rangeFor(snapshot,offset,0,doc);
    assert.ok(range);assert.deepEqual(range.start,range.end);
  }
  const atEnd=U.rangeFor(snapshot,snapshot.text.length,0,doc);
  assert.equal(atEnd.end.node,last);assert.equal(atEnd.end.offset,last.nodeValue.length);
});
test('opt-outs, sensitive fields, and unsupported editor models are excluded from mutation',()=>{
  const field=element('INPUT');field.type='text';field.getAttribute=key=>key==='autocomplete'?'cc-number':null;
  assert.equal(U.isEligible(field),false);
  field.getAttribute=()=>null;field.type='email';assert.equal(U.isEligible(field),false);
  field.type='password';assert.equal(U.isEligible(field),false);
  field.type='text';field.id='cpf';assert.equal(U.isEligible(field),false);
  field.id='plain';field.closest=()=>({});assert.equal(U.isEligible(field),false);
  const rich=element('DIV');rich.matches=()=>true;assert.equal(U.plainEditorSupport(rich),false);
});
test('direct model-editor support is scoped to the ChatGPT composer',()=>{
  const composer=element('DIV');
  composer.matches=selector=>selector==='.ProseMirror[role="textbox"][contenteditable="true"][data-composer-markdown]';
  composer.closest=selector=>selector==='[data-composer-input]'?{}:null;
  assert.equal(U.chatGPTEditorSupport(composer,'chatgpt.com'),true);
  assert.equal(U.chatGPTEditorSupport(composer,'chat.openai.com'),true);
  assert.equal(U.chatGPTEditorSupport(composer,'example.com'),false);
  composer.matches=()=>false;assert.equal(U.chatGPTEditorSupport(composer,'chatgpt.com'),false);
  composer.matches=selector=>selector==='.ProseMirror[role="textbox"][contenteditable="true"][data-composer-markdown]';
  composer.closest=selector=>selector==='[data-composer-input]'?{}:({});assert.equal(U.chatGPTEditorSupport(composer,'chatgpt.com'),false);
});
test('applied suggestion keeps the other findings of the last scan',()=>{
  const text='Eu vo sair. Voce vem? Ela foi embora';
  const first={offset:3,length:2,rule:{id:'A'}}, second={offset:12,length:4,rule:{id:'B'}}, end={offset:text.length,length:0,rule:{id:'C'}};
  const overlap={offset:0,length:5,rule:{id:'D'}}, samePoint={offset:text.length,length:0,rule:{id:'E'}};
  assert.deepEqual(U.matchesAfterEdit([overlap,first,second,end],first,'vou'),[{...second,offset:13},{...end,offset:text.length+1}]);
  assert.deepEqual(U.matchesAfterEdit([first,second,end],second,'Você'),[first,end]);
  assert.deepEqual(U.matchesAfterEdit([first,end,samePoint],end,'.'),[first]);
  assert.equal(U.sameMatch(second,{...second}),true);
  assert.equal(U.sameMatch(second,{...second,rule:{id:'Z'}}),false);
});
test('private fields are recognised by autocomplete tokens, names and a remembered password type',()=>{
  const field=(attributes={},extra={})=>Object.assign(element('INPUT'),{type:'text',getAttribute:key=>attributes[key]??null},extra);
  assert.equal(U.isEligible(field()),true);
  assert.equal(U.isEligible(field({autocomplete:'billing cc-number'})),false,'tokens after a section or billing prefix count');
  assert.equal(U.isEligible(field({autocomplete:'section-a one-time-code'})),false);
  assert.equal(U.isEligible(field({inputmode:'numeric'})),false);
  for (const id of ['userPin','pwd','passcode','apiKey','cardNumber','totp','iban','otp_code','codigoVerificacao','chavePix']) assert.equal(U.isEligible(field({},{id})),false,id);
  for (const id of ['pinterest','opiniao','passagem','mensagem','comentario']) assert.equal(U.isEligible(field({},{id})),true,id);
  assert.equal(U.isEligible(field({name:'email'})),false,'an e-mail address input is not prose');
  const body=Object.assign(element('TEXTAREA'),{getAttribute:key=>key==='aria-label'?'Corpo do e-mail':null});
  assert.equal(U.isEligible(body),true,'the body of an e-mail is prose');
  const secret=field();secret.type='password';
  assert.equal(U.isEligible(secret),false);
  secret.type='text';
  assert.equal(U.isEligible(secret),false,'"show password" does not turn a password into reviewable text');
  const listed=field();
  U.rememberPasswordFields({querySelectorAll:()=>[listed]});
  assert.equal(U.isEligible(listed),false);
});
test('the personal dictionary is bounded: single words, limited length and count',()=>{
  assert.deepEqual(U.cleanDictionary([' ARTT ','artt','duas palavras','x'.repeat(61),'',42,'Tocantins']),['artt','42','tocantins']);
  assert.deepEqual(U.cleanDictionary('não é lista'),[]);
  assert.equal(U.cleanDictionary(Array.from({length:6000},(_,i)=>'p'+i)).length,5000);
});
test('AI messages name the API service only when the text went there',()=>{
  const M=require('../messages.js');
  assert.match(M.aiError('AI_UNAVAILABLE'),/IA local está indisponível/);
  assert.match(M.aiError('AI_UNAVAILABLE','api.openai.com'),/api\.openai\.com/);
  assert.match(M.aiError('AI_KEY_MISSING'),/Configurar-IA-API\.command/);
  assert.match(M.aiError('QUALQUER'),/Não foi possível/);
  assert.match(M.checkError('ENGINE_STARTING'),/iniciando/);
  assert.match(M.newToken(),/^[a-f0-9]{32}$/);
});
