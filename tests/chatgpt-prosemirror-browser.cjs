// Isolated Chromium test of the ChatGPT-shaped composer with real ProseMirror.
// Dev dependencies: playwright, esbuild, prosemirror-model/state/view/schema-basic.
// NODE_PATH and ARTT_PM_MODULES may point to where they are installed (default: this
// folder). No live ChatGPT text is used. ARTT_NO_SANDBOX=1 is for containers.
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const {chromium} = require('playwright');
const esbuild = require('esbuild');

(async () => {
  const bundle = await esbuild.build({
    stdin:{contents:`
      import {schema} from 'prosemirror-schema-basic';
      import {EditorState} from 'prosemirror-state';
      import {EditorView} from 'prosemirror-view';
      const text = 'Olá 👋 Voçe aqui.';
      window.view = new EditorView(document.querySelector('[data-composer-input]'), {
        attributes:{role:'textbox','data-composer-markdown':'', 'aria-label':'Trabalhe com o ChatGPT'},
        state:EditorState.create({schema,doc:schema.node('doc',null,[schema.node('paragraph',null,[schema.text(text)])])}),
        dispatchTransaction(transaction) { this.updateState(this.state.apply(transaction)); }
      });
    `,resolveDir:process.env.ARTT_PM_MODULES || __dirname},
    bundle:true,write:false,format:'iife',platform:'browser'
  });
  // Created only after the bundle is built, so that a missing dependency leaves nothing behind.
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'artt-chatgpt-'));
  const extension = path.join(temp, 'extension');
  fs.cpSync(path.resolve(__dirname, '../extension'), extension, {recursive:true});
  let context;
  try {
    context = await chromium.launchPersistentContext(path.join(temp,'profile'), {
      channel:'chromium',headless:true,
      args:[`--disable-extensions-except=${extension}`,`--load-extension=${extension}`,...(process.env.ARTT_NO_SANDBOX ? ['--no-sandbox'] : [])],
      viewport:{width:1100,height:800}
    });
    const worker = context.serviceWorkers()[0] || await context.waitForEvent('serviceworker');
    await worker.evaluate(() => {
      globalThis.fetch = async (url, init) => {
        if (url.endsWith('/v2/check')) {
          const value = new URLSearchParams(init.body).get('text');
          if (value === 'Olá 👋 Você aqui') return new Response(JSON.stringify({matches:[{offset:value.length,length:0,message:'Adicione ponto final.',replacements:[{value:'.'}],rule:{issueType:'grammar',category:{id:'PUNCTUATION'}}}]}),{status:200});
          if (value === 'Olá 👋 Você,, aqui.') return new Response(JSON.stringify({matches:[{offset:value.indexOf(',,')+1,length:1,message:'Remova a vírgula repetida.',replacements:[{value:''}],rule:{issueType:'typographical',category:{id:'PUNCTUATION'}}}]}),{status:200});
          const offset = value.indexOf('Voçe');
          return new Response(JSON.stringify({matches:offset < 0 ? [] : [{offset,length:4,message:'Possível erro de ortografia',replacements:[{value:'Você'}],rule:{issueType:'misspelling'}}]}),{status:200});
        }
        if (url.endsWith('/v1/health')) return new Response(JSON.stringify({status:'ok',aiConfigured:true,aiModel:'teste',aiProvider:'local',aiRemote:false}),{status:200});
        if (url.endsWith('/v1/rewrite')) return new Response(JSON.stringify({text:'Olá 👋 Você aqui.'}),{status:200});
        throw new Error('Unexpected URL');
      };
      // debugOpenOverlay opens the overlay's shadow root, which is closed in normal use.
      return chrome.storage.local.set({enabled:true,language:'pt-BR',pausedSites:[],dictionary:[],debugOpenOverlay:true});
    });
    const page = await context.newPage();
    const errors=[];
    page.on('pageerror',e=>errors.push(e.message));
    await page.route('https://chatgpt.com/__artt_fixture', route => route.fulfill({contentType:'text/html',body:'<!doctype html><meta charset="utf-8"><style>body{font:18px system-ui;margin:50px}.ProseMirror{border:1px solid #aaa;padding:20px;min-height:100px}</style><div data-composer-input=""></div><script src="/pm.js"></script>'}));
    await page.route('https://chatgpt.com/pm.js', route => route.fulfill({contentType:'text/javascript',body:bundle.outputFiles[0].text}));
    await page.goto('https://chatgpt.com/__artt_fixture');
    await page.locator('.ProseMirror').focus();
    await page.locator('[data-artt-overlay] #badge').filter({hasText:/sugest/}).waitFor({timeout:10000});
    await page.locator('[data-artt-overlay] #badge').click();
    await page.locator('[data-artt-overlay] .suggest').filter({hasText:/^Você$/}).click();
    assert.equal(await page.evaluate(()=>window.view.state.doc.textContent),'Olá 👋 Você aqui.');
    assert.equal(await page.locator('.ProseMirror').textContent(),'Olá 👋 Você aqui.');
    const undo = await page.evaluate(()=>{window.view.focus();return document.execCommand('undo');});
    assert.equal(undo,true);
    assert.equal(await page.evaluate(()=>window.view.state.doc.textContent),'Olá 👋 Voçe aqui.');
    await page.locator('[data-artt-overlay] #badge').filter({hasText:/sugest/}).waitFor({timeout:10000});
    await page.locator('[data-artt-overlay] #badge').click();
    await page.evaluate(()=>window.view.dispatch(window.view.state.tr.insertText('Texto alterado depois da revisão.',1,window.view.state.doc.content.size)));
    // The stale card either refuses the click or was already closed by the extension.
    try { await page.locator('[data-artt-overlay] .suggest').filter({hasText:/^Você$/}).click({timeout:1500}); } catch (_) {}
    assert.equal(await page.evaluate(()=>window.view.state.doc.textContent),'Texto alterado depois da revisão.');

    await page.evaluate(()=>window.view.dispatch(window.view.state.tr.insertText('Olá 👋 Voçe aqui.',1,window.view.state.doc.content.size)));
    await page.locator('.ProseMirror').focus();
    await page.locator('[data-artt-overlay] #badge').filter({hasText:/sugest/}).waitFor({timeout:10000});
    await page.locator('[data-artt-overlay] #badge').click();
    await page.locator('[data-artt-overlay] .secondary').filter({hasText:'Melhorar com IA'}).click();
    await page.locator('[data-artt-overlay] .suggest').filter({hasText:'Aplicar no campo'}).waitFor();
    await page.locator('[data-artt-overlay] .suggest').filter({hasText:'Aplicar no campo'}).click();
    assert.equal(await page.evaluate(()=>window.view.state.doc.textContent),'Olá 👋 Você aqui.');

    await page.evaluate(()=>window.view.dispatch(window.view.state.tr.insertText('Olá 👋 Você aqui',1,window.view.state.doc.content.size)));
    await page.locator('.ProseMirror').focus();
    await page.locator('[data-artt-overlay] #badge').filter({hasText:/sugest/}).waitFor({timeout:10000});
    await page.locator('[data-artt-overlay] #badge').click();
    assert.equal(await page.locator('[data-artt-overlay] #card .label').last().textContent(),'PONTUAÇÃO');
    await page.locator('[data-artt-overlay] .suggest').filter({hasText:/^\.$/}).click();
    assert.equal(await page.evaluate(()=>window.view.state.doc.textContent),'Olá 👋 Você aqui.');

    await page.evaluate(()=>window.view.dispatch(window.view.state.tr.insertText('Olá 👋 Você,, aqui.',1,window.view.state.doc.content.size)));
    await page.locator('.ProseMirror').focus();
    await page.locator('[data-artt-overlay] #badge').filter({hasText:/sugest/}).waitFor({timeout:10000});
    await page.locator('[data-artt-overlay] #badge').click();
    await page.locator('[data-artt-overlay] .suggest').filter({hasText:'(remover)'}).click();
    assert.equal(await page.evaluate(()=>window.view.state.doc.textContent),'Olá 👋 Você, aqui.');
    assert.deepEqual(errors,[]);
    console.log('ChatGPT-shaped real ProseMirror: direct replacement, state synchronization, UTF-16 emoji, undo, stale refusal, AI apply, punctuation insertion/removal passed');
  } finally {
    if (context) await context.close();
    fs.rmSync(temp,{recursive:true,force:true});
  }
})().catch(error=>{console.error(error);process.exitCode=1;});
