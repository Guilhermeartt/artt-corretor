// Developer integration test. Requires Playwright, Chromium and the local engine.
// Runs an isolated temporary extension copy; no production file is modified.
// Run through run-browser.py. ARTT_SCREENSHOT_DIR keeps the layout screenshots;
// ARTT_NO_SANDBOX=1 is for containers where Chromium cannot use its sandbox.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const {chromium} = require('playwright');

(async () => {
  const source = path.resolve(__dirname, '../extension');
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'artt-ui-'));
  const ext = path.join(temp, 'extension');
  fs.cpSync(source, ext, {recursive: true});
  let context;
  const passed = [];
  try {
    context = await chromium.launchPersistentContext(path.join(temp,'profile'), {
      channel:'chromium', headless:true,
      ...(process.env.ARTT_BROWSER_PATH ? {executablePath:process.env.ARTT_BROWSER_PATH} : {}),
      args:[`--disable-extensions-except=${ext}`,`--load-extension=${ext}`,...(process.env.ARTT_NO_SANDBOX ? ['--no-sandbox'] : [])],
      viewport:{width:1100,height:1000}
    });
    let worker = context.serviceWorkers()[0];
    if (!worker) worker = await context.waitForEvent('serviceworker',{timeout:15000});
    const extensionID = new URL(worker.url()).hostname;
    await worker.evaluate(() => {
      const originalFetch = globalThis.fetch;
      globalThis.fetch = (url, init) => {
        if (url === 'http://127.0.0.1:8081/v2/check') {
          const value = new URLSearchParams(init.body).get('text');
          let match;
          if (value === '👋 Frase sem ponto') match = {offset:value.length,length:0,message:'Adicione ponto final.',replacements:[{value:'.'}],rule:{issueType:'grammar',category:{id:'PUNCTUATION'}}};
          if (value === '👋 Frase,, com vírgula.') match = {offset:value.indexOf(',,')+1,length:1,message:'Remova a vírgula repetida.',replacements:[{value:''}],rule:{issueType:'typographical',category:{id:'PUNCTUATION'}}};
          if (match) return Promise.resolve(new Response(JSON.stringify({matches:[match]}),{status:200,headers:{'Content-Type':'application/json'}}));
        }
        // The optional AI is mocked whatever this computer has configured: a local model, or the API
        // mode while arttRemoteHost names a service. arttRewrites keeps what was asked of the engine.
        const json = (status, body) => Promise.resolve(new Response(JSON.stringify(body),{status,headers:{'Content-Type':'application/json'}}));
        const remoteHost = globalThis.arttRemoteHost || null;
        if (url === 'http://127.0.0.1:8081/v1/health') return json(200, remoteHost
          ? {status:'ok',aiConfigured:true,aiModel:'teste',aiProvider:'api',aiRemote:true,aiHost:remoteHost}
          : {status:'ok',aiConfigured:true,aiModel:'teste',aiProvider:'local',aiRemote:false});
        if (url === 'http://127.0.0.1:8081/v1/rewrite') {
          const body = JSON.parse(init.body);
          (globalThis.arttRewrites ||= []).push(body);
          if (body.text.includes('[indisponível]')) return json(503, {error:'AI_UNAVAILABLE'});
          // Like the engine: in the API mode a text is only accepted with the consent for that address.
          if (remoteHost && !(body.remote === true && body.remoteHost === remoteHost)) return json(428, {error:'REMOTE_CONSENT_REQUIRED',aiHost:remoteHost});
          return json(200, {text:'Versão melhorada: '+body.text,remote:!!remoteHost});
        }
        return originalFetch(url, init);
      };
    });
    // The overlay is a closed shadow root in normal use; this flag, which only the extension's
    // own storage can hold, opens it so the test can look inside.
    await worker.evaluate(()=>chrome.storage.local.set({enabled:true,language:'pt-BR',dictionary:[],pausedSites:[],debugOpenOverlay:true}));
    // A card whose text changed underneath either refuses the click or is already closed.
    const clickIfStillThere = async locator => { try { await locator.click({timeout:1500}); } catch (_) {} };
    // Presses the badge until the card with the wanted button is open. A text that the page
    // changed without an input event is noticed within 200 ms; until then the badge still counts
    // the findings of the old text, and a press on it starts the new review and opens no card.
    const openCard = async (badge, wanted) => {
      for (let attempt = 1; ; attempt++) {
        await badge.filter({hasText:/sugest/}).waitFor({timeout:30000});
        await badge.click();
        try { await wanted.waitFor({timeout:2000}); return; }
        catch (error) { if (attempt === 5) throw error; }
      }
    };
    const keepScreenshot = (target, name) => process.env.ARTT_SCREENSHOT_DIR ? target.screenshot({path:path.join(process.env.ARTT_SCREENSHOT_DIR,name)}) : null;
    const page = await context.newPage();
    const errors = [];
    page.on('pageerror', e=>errors.push(e.message));
    await page.goto(process.env.ARTT_FIXTURE_URL);

    if (!process.env.ARTT_LAYOUT_ONLY && !process.env.ARTT_LEXICAL_ONLY) {
    const popup = await context.newPage();
    await popup.goto(`chrome-extension://${extensionID}/popup.html`);
    await popup.locator('#review-text').fill('😀 Voçe chegou. Eu vai para a escola.');
    await popup.locator('#check-button').click();
    await popup.locator('#results .result').first().waitFor({timeout:30000});
    assert(await popup.locator('#results .result').count()>=2);
    await popup.locator('#results .replacement').filter({hasText:/^Você$/}).click();
    assert((await popup.locator('#review-text').inputValue()).startsWith('😀 Você chegou.'));
    await popup.locator('#results .replacement').filter({hasText:/^Eu vou$/}).waitFor({timeout:30000});
    passed.push('popup: real spelling + grammar, UTF-16 emoji and explicit replacement');

    await popup.locator('#review-text').fill('O texto está correto.');
    await popup.locator('#check-button').click();
    await popup.locator('#results .result.ok').waitFor({timeout:30000});
    assert.equal(await popup.locator('#results .result.ok').textContent(),'Tudo certo. Nada para corrigir.');
    passed.push('popup: completed review without matches shows confirmation');

    await popup.locator('#review-text').fill('👋 Frase sem ponto');
    await popup.locator('#check-button').click();
    await popup.locator('#results .result-label').filter({hasText:'Pontuação'}).waitFor();
    await popup.locator('#results .replacement').filter({hasText:/^\.$/}).click();
    assert.equal(await popup.locator('#review-text').inputValue(),'👋 Frase sem ponto.');
    await popup.locator('#review-text').fill('👋 Frase,, com vírgula.');
    await popup.locator('#check-button').click();
    await popup.locator('#results .result-label').filter({hasText:'Pontuação'}).waitFor();
    await popup.locator('#results .replacement').filter({hasText:'(remover)'}).click();
    assert.equal(await popup.locator('#review-text').inputValue(),'👋 Frase, com vírgula.');
    passed.push('popup punctuation: UTF-16 insertion and duplicate comma removal by click');

    await page.bringToFront();
    await page.locator('#plain').fill('Eu vai para a escola.');
    await page.locator('[data-artt-overlay] #badge').filter({hasText:/sugest/}).waitFor({timeout:30000});
    await page.locator('[data-artt-overlay] #badge').click();
    await page.locator('[data-artt-overlay] .suggest').filter({hasText:/^Eu vou$/}).click();
    assert.equal(await page.locator('#plain').inputValue(),'Eu vou para a escola.');
    passed.push('inline textarea: explicit real grammar replacement');

    await page.locator('#simple').fill('Voçe chegou.');
    await page.locator('[data-artt-overlay] #badge').filter({hasText:/sugest/}).waitFor({timeout:30000});
    await page.locator('[data-artt-overlay] #badge').click();
    await page.locator('[data-artt-overlay] .suggest').filter({hasText:/^Você$/}).click();
    assert.equal(await page.locator('#simple').inputValue(),'Você chegou.');
    passed.push('inline input: clicking the correct word replaces the field text');

    await page.locator('#rich').evaluate(el=>{el.innerHTML='<p>Olá, <strong>Voçe</strong> chegou.</p><p>Outro parágrafo.</p>';el.focus();el.dispatchEvent(new InputEvent('input',{bubbles:true}));});
    await page.locator('[data-artt-overlay] .line[aria-label="Revisar: Voçe"]').waitFor({timeout:30000});
    await page.locator('[data-artt-overlay] .line[aria-label="Revisar: Voçe"]').click();
    await page.locator('[data-artt-overlay] .suggest').filter({hasText:/^Você$/}).click();
    assert.equal(await page.locator('#rich strong').textContent(),'Você');
    assert.equal(await page.locator('#rich p').count(),2);
    assert.equal(await page.locator('#rich p').nth(1).textContent(),'Outro parágrafo.');
    passed.push('contenteditable: preserves strong markup and paragraphs');

    await page.locator('#plain').fill('👋 Frase sem ponto');
    await page.locator('[data-artt-overlay] #badge').filter({hasText:/sugest/}).waitFor({timeout:30000});
    await page.locator('[data-artt-overlay] #badge').click();
    assert.equal(await page.locator('[data-artt-overlay] #card .label').last().textContent(),'PONTUAÇÃO');
    await page.locator('[data-artt-overlay] .suggest').filter({hasText:/^\.$/}).click();
    assert.equal(await page.locator('#plain').inputValue(),'👋 Frase sem ponto.');
    await page.locator('#simple').fill('👋 Frase,, com vírgula.');
    await page.locator('[data-artt-overlay] #badge').filter({hasText:/sugest/}).waitFor({timeout:30000});
    await page.locator('[data-artt-overlay] #badge').click();
    await page.locator('[data-artt-overlay] .suggest').filter({hasText:'(remover)'}).click();
    assert.equal(await page.locator('#simple').inputValue(),'👋 Frase, com vírgula.');
    passed.push('inline punctuation: UTF-16 insertion in textarea and removal in input');

    await page.locator('#rich').fill('👋 Frase sem ponto');
    await page.locator('[data-artt-overlay] #badge').filter({hasText:/sugest/}).waitFor({timeout:30000});
    await page.locator('[data-artt-overlay] #badge').click();
    await page.locator('[data-artt-overlay] .suggest').filter({hasText:/^\.$/}).click();
    assert.equal(await page.locator('#rich').textContent(),'👋 Frase sem ponto.');
    passed.push('contenteditable punctuation: zero-length insertion at text end');

    await page.locator('#unsupported').fill('Voçe chegou.');
    await page.locator('[data-artt-overlay] #badge').filter({hasText:/sugest/}).waitFor({timeout:30000});
    await page.locator('[data-artt-overlay] #badge').click();
    assert(await page.locator('[data-artt-overlay] .suggest').filter({hasText:'Copiar: Você'}).count(),await page.locator('[data-artt-overlay] #card').innerText());
    assert.equal(await page.locator('#unsupported').textContent(),'Voçe chegou.');
    passed.push('modeled rich editor: offers copy and does not mutate');

    await page.locator('#unsupported').fill('👋 Frase,, com vírgula.');
    await page.locator('[data-artt-overlay] #badge').filter({hasText:/sugest/}).waitFor({timeout:30000});
    await page.locator('[data-artt-overlay] #badge').click();
    await page.locator('[data-artt-overlay] #card .note').filter({hasText:'Remova o trecho destacado manualmente.'}).waitFor();
    assert.equal(await page.locator('[data-artt-overlay] .suggest').filter({hasText:'(remover)'}).count(),0);
    assert.equal(await page.locator('#unsupported').textContent(),'👋 Frase,, com vírgula.');
    passed.push('modeled rich editor: punctuation removal gives manual guidance');

    for (const id of ['secret','address','card','disabled-check']) {
      await page.locator('#'+id).focus();
      assert.equal(await page.locator('[data-artt-overlay] #badge').isVisible(),false);
    }
    passed.push('sensitive and opted-out fields: no inline review');

    await worker.evaluate(()=>chrome.storage.local.set({pausedSites:['127.0.0.1']}));
    await page.locator('#plain').fill('Voçe chegou.');
    await page.waitForTimeout(900);
    assert.equal(await page.locator('[data-artt-overlay] #badge').isVisible(),false);
    await worker.evaluate(()=>chrome.storage.local.set({pausedSites:[],dictionary:['voçe']}));
    await page.locator('#plain').fill('Voçe chegou.');
    await page.locator('[data-artt-overlay] #badge').filter({hasText:'texto revisado'}).waitFor({timeout:30000});
    passed.push('pause and personal dictionary affect inline checks');

    // Manual popup checks remain usable when automatic checks are disabled.
    await worker.evaluate(()=>chrome.storage.local.set({enabled:false,dictionary:[]}));
    await popup.locator('#review-text').fill('Voçe chegou.');
    await popup.locator('#check-button').click();
    await popup.locator('#results .replacement').filter({hasText:/^Você$/}).waitFor({timeout:30000});
    passed.push('manual popup review remains available while automatic checks are off');

    await popup.locator('#review-text').fill('Voçe chegou.');
    await popup.locator('#check-button').click();
    await popup.locator('#review-text').fill('Texto atualizado sem aquele erro.');
    await popup.waitForTimeout(2500);
    assert.equal(await popup.locator('#results .replacement').count(),0);
    assert.equal(await popup.locator('#review-text').inputValue(),'Texto atualizado sem aquele erro.');
    passed.push('stale popup result does not overwrite edited text');

    await popup.locator('#review-text').fill('Texto para IA.');
    await popup.locator('#rewrite-button').click();
    await popup.locator('#rewrite-preview').waitFor();
    assert.equal(await popup.locator('#review-text').inputValue(),'Texto para IA.');
    assert.equal(await popup.locator('#rewrite-suggestion').inputValue(),'Versão melhorada: Texto para IA.');
    await popup.locator('#review-text').fill('Texto mudou.');
    assert.equal(await popup.locator('#rewrite-preview').isVisible(),false);
    await popup.locator('#rewrite-button').click();
    await popup.locator('#rewrite-apply').click();
    assert.equal(await popup.locator('#review-text').inputValue(),'Versão melhorada: Texto mudou.');
    passed.push('popup IA: preview, stale invalidation, explicit apply');
    await popup.locator('#review-text').fill('[indisponível]');
    await popup.locator('#rewrite-button').click();
    await popup.locator('#review-status').filter({hasText:/IA local está indisponível/}).waitFor();
    passed.push('popup IA: 503 leaves text unchanged');

    await worker.evaluate(()=>chrome.storage.local.set({enabled:true,pausedSites:[]}));
    await page.bringToFront();
    await page.locator('#plain').fill('Texto no campo.');
    await page.locator('[data-artt-overlay] #badge').waitFor({timeout:30000});
    await page.locator('[data-artt-overlay] #badge').click();
    await page.locator('[data-artt-overlay] .secondary').filter({hasText:'Melhorar com IA'}).click();
    await page.locator('[data-artt-overlay] .ai-preview').nth(1).waitFor();
    assert.equal(await page.locator('#plain').inputValue(),'Texto no campo.');
    await page.locator('[data-artt-overlay] .suggest').filter({hasText:'Aplicar no campo'}).click();
    assert.equal(await page.locator('#plain').inputValue(),'Versão melhorada: Texto no campo.');
    passed.push('inline IA: preview and explicit apply in simple textarea');

    await page.locator('#plain').fill('Texto inicial.');
    await page.locator('[data-artt-overlay] #badge').waitFor({timeout:30000});
    await page.locator('[data-artt-overlay] #badge').click();
    await page.locator('[data-artt-overlay] .secondary').filter({hasText:'Melhorar com IA'}).click();
    await page.locator('[data-artt-overlay] .suggest').filter({hasText:'Aplicar no campo'}).waitFor();
    await page.locator('#plain').evaluate(el=>{el.value='Texto mudado fora do evento.';});
    await clickIfStillThere(page.locator('[data-artt-overlay] .suggest').filter({hasText:'Aplicar no campo'}));
    assert.equal(await page.locator('#plain').inputValue(),'Texto mudado fora do evento.');
    passed.push('inline IA: stale snapshot refuses replacement');

    await page.locator('#unsupported').fill('Texto rico.');
    await page.locator('[data-artt-overlay] #badge').waitFor({timeout:30000});
    await page.locator('[data-artt-overlay] #badge').click();
    await page.locator('[data-artt-overlay] .secondary').filter({hasText:'Melhorar com IA'}).click();
    await page.locator('[data-artt-overlay] .suggest').filter({hasText:'Copiar sugestão'}).waitFor();
    assert.equal(await page.locator('[data-artt-overlay] .suggest').filter({hasText:'Aplicar no campo'}).count(),0);
    assert.equal(await page.locator('#unsupported').textContent(),'Texto rico.');
    passed.push('modeled rich editor IA: copy only, no mutation');

    // IA por API: the address is confirmed on every send and nothing leaves before the answer.
    const useAPI = host => worker.evaluate(value => { globalThis.arttRemoteHost = value; globalThis.arttRewrites = []; }, host);
    const rewrites = () => worker.evaluate(() => globalThis.arttRewrites.map(body => [body.remote === true, body.remoteHost || null]));
    await useAPI('api.exemplo.test');
    await popup.bringToFront();
    await popup.locator('#review-text').fill('Texto para a API.');
    await popup.locator('#rewrite-button').click();
    await popup.locator('#remote-confirm').waitFor();
    assert.equal(await popup.locator('#remote-confirm-title').textContent(),'Enviar este texto para api.exemplo.test?');
    assert.equal(await popup.locator('#mode-label').textContent(),'LOCAL + API');
    assert.match(await popup.locator('#privacy-note').textContent(),/api\.exemplo\.test só quando você confirma/);
    await popup.locator('#remote-cancel').click();
    await popup.locator('#review-status').filter({hasText:'Nada saiu do seu computador'}).waitFor();
    assert.equal(await popup.locator('#remote-confirm').isVisible(),false);
    assert.deepEqual(await rewrites(),[]);
    await popup.locator('#rewrite-button').click();
    await popup.locator('#remote-send').filter({hasText:'Enviar para api.exemplo.test'}).click();
    await popup.locator('#rewrite-preview').waitFor();
    assert.equal(await popup.locator('#rewrite-suggestion').inputValue(),'Versão melhorada: Texto para a API.');
    assert.equal(await popup.locator('#review-text').inputValue(),'Texto para a API.');
    assert.deepEqual(await rewrites(),[[true,'api.exemplo.test']]);
    passed.push('popup IA por API: address confirmed on every send, cancel sends nothing');

    // The service changed between the question and the answer: the new address is asked about.
    await popup.locator('#rewrite-button').click();
    await popup.locator('#remote-confirm').waitFor();
    await useAPI('outro.exemplo.test');
    await popup.locator('#remote-send').click();
    await popup.locator('#remote-confirm-title').filter({hasText:'Enviar este texto para outro.exemplo.test?'}).waitFor();
    assert.equal(await popup.locator('#rewrite-preview').isVisible(),false);
    assert.deepEqual(await rewrites(),[[true,'api.exemplo.test']]);
    await popup.locator('#remote-cancel').click();
    assert.deepEqual(await rewrites(),[[true,'api.exemplo.test']]);
    passed.push('popup IA por API: consent for one address does not cover another');

    await useAPI('api.exemplo.test');
    await page.bringToFront();
    const overlayPart = selector => page.locator('[data-artt-overlay] '+selector);
    await page.locator('#plain').fill('Texto do campo para a API.');
    await overlayPart('#badge').filter({hasText:/texto revisado/}).waitFor({timeout:30000});
    await overlayPart('#badge').click();
    await overlayPart('.secondary').filter({hasText:'Melhorar com IA'}).click();
    await overlayPart('.message').filter({hasText:'Enviar este texto para api.exemplo.test?'}).waitFor();
    assert.deepEqual(await rewrites(),[]);
    await overlayPart('.secondary').filter({hasText:'Cancelar'}).click();
    await overlayPart('#card').waitFor({state:'hidden'});
    assert.deepEqual(await rewrites(),[]);
    await overlayPart('#badge').click();
    await overlayPart('.secondary').filter({hasText:'Melhorar com IA ↗'}).click();
    await overlayPart('.note').filter({hasText:'sai do seu computador'}).waitFor();
    await overlayPart('.suggest').filter({hasText:'Enviar para api.exemplo.test'}).click();
    await overlayPart('.label').filter({hasText:'SUGESTÃO DA IA POR API'}).waitFor();
    assert.equal(await page.locator('#plain').inputValue(),'Texto do campo para a API.');
    await overlayPart('.suggest').filter({hasText:'Aplicar no campo'}).click();
    assert.equal(await page.locator('#plain').inputValue(),'Versão melhorada: Texto do campo para a API.');
    assert.deepEqual(await rewrites(),[[true,'api.exemplo.test']]);
    passed.push('inline IA por API: confirmation card, cancel sends nothing, send shows preview and applies');
    await useAPI(null);
    }

    if (!process.env.ARTT_LAYOUT_ONLY) {
    // Serve the official Lexical fixture under the WhatsApp hostname. The
    // extension's direct-apply allowlist must match both the host and editor.
    const whatsapp = await context.newPage();
    whatsapp.on('pageerror', e=>errors.push(e.message));
    await whatsapp.route('https://web.whatsapp.com/**', route => {
      const pathname = new URL(route.request().url()).pathname;
      const file = pathname === '/lexical-fixture.bundle.js' ? 'lexical-fixture.bundle.js' : 'lexical-fixture.html';
      return route.fulfill({status:200,contentType:file.endsWith('.js')?'text/javascript':'text/html',body:fs.readFileSync(path.join(source,'tests',file))});
    });
    await whatsapp.goto('https://web.whatsapp.com/');
    await whatsapp.waitForFunction(() => window.lexicalFixture?.paragraphs()[0] === '👋 Voçe chegou.');
    const lexical = whatsapp.locator('#lexical');
    const lexicalBadge = whatsapp.locator('[data-artt-overlay] #badge');
    const lexicalSuggestion = whatsapp.locator('[data-artt-overlay] .suggest');
    await lexical.focus();
    await lexicalBadge.filter({hasText:/sugest/}).waitFor({timeout:30000});
    await lexicalBadge.click();
    await lexicalSuggestion.filter({hasText:/^Você$/}).click();
    await whatsapp.waitForFunction(() => window.lexicalFixture.paragraphs()[0] === '👋 Você chegou.');
    assert.deepEqual(await whatsapp.evaluate(() => window.lexicalFixture.paragraphs()),['👋 Você chegou.','Outro parágrafo.']);
    assert.equal(await whatsapp.locator('#lexical p').first().textContent(),'👋 Você chegou.');
    await whatsapp.evaluate(() => window.lexicalFixture.undo());
    await whatsapp.waitForFunction(() => window.lexicalFixture.paragraphs()[0] === '👋 Voçe chegou.');
    passed.push('WhatsApp Lexical: UTF-16 replacement reaches editor state, rerender and undo');

    await whatsapp.evaluate(() => window.lexicalFixture.setParagraphs(['Primeiro parágrafo.','Voçe chegou.']));
    await whatsapp.waitForFunction(() => window.lexicalFixture.paragraphs()[1] === 'Voçe chegou.');
    await lexical.focus();
    await openCard(lexicalBadge, lexicalSuggestion.filter({hasText:/^Você$/}));
    await lexicalSuggestion.filter({hasText:/^Você$/}).click();
    await whatsapp.waitForFunction(() => window.lexicalFixture.paragraphs()[1] === 'Você chegou.');
    assert.deepEqual(await whatsapp.evaluate(() => window.lexicalFixture.paragraphs()),['Primeiro parágrafo.','Você chegou.']);
    await whatsapp.locator('#lexical p').last().click();
    await whatsapp.keyboard.press('End');
    await whatsapp.keyboard.type(' Sim.');
    await whatsapp.waitForFunction(() => window.lexicalFixture.paragraphs()[1] === 'Você chegou. Sim.');
    passed.push('WhatsApp Lexical: second paragraph direct apply and subsequent typing sync');

    await whatsapp.evaluate(() => window.lexicalFixture.setParagraphs(['👋 Frase,, com vírgula.']));
    await whatsapp.waitForFunction(() => window.lexicalFixture.paragraphs()[0] === '👋 Frase,, com vírgula.');
    await lexical.focus();
    await openCard(lexicalBadge, lexicalSuggestion.filter({hasText:'(remover)'}));
    await lexicalSuggestion.filter({hasText:'(remover)'}).click();
    await whatsapp.waitForFunction(() => window.lexicalFixture.paragraphs()[0] === '👋 Frase, com vírgula.');
    passed.push('WhatsApp Lexical: native deletion updates its model');

    await whatsapp.evaluate(() => window.lexicalFixture.setParagraphs(['Voçe chegou.']));
    await whatsapp.waitForFunction(() => window.lexicalFixture.paragraphs()[0] === 'Voçe chegou.');
    await lexical.focus();
    await openCard(lexicalBadge, lexicalSuggestion.filter({hasText:/^Você$/}));
    await whatsapp.evaluate(() => window.lexicalFixture.setParagraphs(['Texto novo sem aquele erro.']));
    await whatsapp.waitForFunction(() => window.lexicalFixture.paragraphs()[0] === 'Texto novo sem aquele erro.');
    await clickIfStillThere(lexicalSuggestion.filter({hasText:/^Você$/}));
    assert.deepEqual(await whatsapp.evaluate(() => window.lexicalFixture.paragraphs()),['Texto novo sem aquele erro.']);
    passed.push('WhatsApp Lexical: stale card cannot overwrite externally updated editor state');

    await whatsapp.evaluate(() => window.lexicalFixture.setParagraphs(['Voçe chegou.']));
    await whatsapp.waitForFunction(() => window.lexicalFixture.paragraphs()[0] === 'Voçe chegou.');
    await whatsapp.evaluate(() => window.lexicalFixture.formatFirstText());
    await whatsapp.locator('#lexical strong').waitFor();
    await lexical.focus();
    await openCard(lexicalBadge, lexicalSuggestion.filter({hasText:/^Copiar: Você$/}));
    assert.equal(await lexicalSuggestion.filter({hasText:/^Você$/}).count(),0);
    assert.deepEqual(await whatsapp.evaluate(() => window.lexicalFixture.paragraphs()),['Voçe chegou.']);
    passed.push('WhatsApp Lexical: formatted node offers copy fallback without mutating model');

    await whatsapp.close();
    }

    if (!process.env.ARTT_LEXICAL_ONLY) {
    const layout = await context.newPage();
    layout.on('pageerror', e=>errors.push(e.message));
    await layout.goto(new URL('layout-fixture.html', process.env.ARTT_FIXTURE_URL).href);
    const layoutBadge = layout.locator('[data-artt-overlay] #badge');
    const layoutCard = layout.locator('[data-artt-overlay] #card');
    const position = (fieldId, toggleId) => layout.evaluate(({fieldId,toggleId}) => {
      const rect = element => {
        const r = element.getBoundingClientRect();
        return {left:r.left,right:r.right,top:r.top,bottom:r.bottom,width:r.width,height:r.height};
      };
      const host = document.querySelector('[data-artt-overlay]');
      const badge = host?.shadowRoot.querySelector('#badge');
      const field = document.getElementById(fieldId);
      const toggle = toggleId ? document.getElementById(toggleId) : null;
      return {field:rect(field),badge:rect(badge),toggle:toggle&&rect(toggle),
        hidden:badge.hidden,display:getComputedStyle(badge).display,
        hostInDialog:document.getElementById('native-dialog').contains(host),
        hostInFullscreen:!!document.fullscreenElement?.contains(host)};
    },{fieldId,toggleId});
    const overlaps = (a,b) => !!b && a.left < b.right && a.right > b.left && a.top < b.bottom && a.bottom > b.top;
    const assertAnchored = (state, label) => {
      assert.equal(state.hidden,false,`${label}: badge hidden`);
      assert.notEqual(state.display,'none',`${label}: badge display:none`);
      assert(state.badge.left < state.field.right && state.badge.right > state.field.left,`${label}: badge far from field horizontally`);
      assert(state.badge.top < state.field.bottom+45 && state.badge.bottom > state.field.top-45,`${label}: badge far from field vertically`);
      assert(!overlaps(state.badge,state.toggle),`${label}: badge overlaps adjacent toggle`);
    };
    const assertCardUsable = async label => {
      const badgeHit = await layout.evaluate(() => {
        const shadow = document.querySelector('[data-artt-overlay]').shadowRoot;
        const host = shadow.host;
        const badge = shadow.querySelector('#badge');
        const r = badge.getBoundingClientRect();
        const centerX = r.left+r.width/2, centerY = r.top+r.height/2;
        const shadowHit = shadow.elementFromPoint(centerX,centerY);
        const documentHit = document.elementFromPoint(centerX,centerY);
        const describe = node => node && `${node.tagName || node.nodeName}#${node.id || ''}.${node.className || ''}`;
        // The badge label is a span inside the button; a press on it reaches the badge.
        return {ok:shadowHit === badge || badge.contains(shadowHit),shadowHit:describe(shadowHit),documentHit:describe(documentHit),
          badgeRect:{left:r.left,top:r.top,right:r.right,bottom:r.bottom},hostRect:host.getBoundingClientRect().toJSON(),
          viewport:{width:innerWidth,height:innerHeight},scroll:{x:scrollX,y:scrollY}};
      });
      assert.equal(badgeHit.ok,true,`${label}: badge center is not the hit target: ${JSON.stringify(badgeHit)}`);
      await layoutBadge.click();
      await layoutCard.waitFor({state:'visible'});
      const cardRect = await layoutCard.boundingBox();
      const viewport = layout.viewportSize();
      assert(cardRect && cardRect.width>100 && cardRect.height>40,`${label}: empty popup`);
      assert(cardRect.x < viewport.width && cardRect.y < viewport.height && cardRect.x+cardRect.width>0 && cardRect.y+cardRect.height>0,`${label}: popup outside viewport`);
      const cardHit = await layout.evaluate(() => {
        const shadow = document.querySelector('[data-artt-overlay]').shadowRoot;
        const card = shadow.querySelector('#card');
        const r = card.getBoundingClientRect();
        const hit = shadow.elementFromPoint(r.left+r.width/2,r.top+r.height/2);
        return hit === card || card.contains(hit);
      });
      assert.equal(cardHit,true,`${label}: popup center is not the hit target`);
    };

    // A textarea can be inside two independent scroll clips. The badge follows
    // its visible position and disappears when the inner scroller clips it.
    await layout.locator('#nested-area').fill('Voçe chegou.');
    await layoutBadge.filter({hasText:/sugest/}).waitFor({timeout:30000});
    assertAnchored(await position('nested-area','nested-toggle'),'nested initial');
    await layout.locator('#nested-inner').evaluate(el=>{el.scrollTop=0;});
    await layout.waitForFunction(() => document.querySelector('[data-artt-overlay]')?.shadowRoot.querySelector('#badge')?.hidden === true);
    await layout.locator('#nested-area').scrollIntoViewIfNeeded();
    await layoutBadge.filter({hasText:/sugest/}).waitFor({timeout:10000});
    assertAnchored(await position('nested-area','nested-toggle'),'nested after scroll');
    await keepScreenshot(layout, 'artt-layout-nested.png');
    await assertCardUsable('nested scroller');
    await layout.locator('[data-artt-overlay] .suggest').filter({hasText:/^Você$/}).click();
    assert.equal(await layout.locator('#nested-area').inputValue(),'Você chegou.');
    passed.push('nested scrollers: badge clips/reanchors, popup clickable, only textarea corrected');

    // A layout change moves the editor without scrolling. The badge may be
    // anchored to either edge, so move the whole control instead of asserting
    // that changing only its height must move a top-anchored badge.
    await layout.locator('#resize-area').fill('Voçe chegou.');
    await layoutBadge.filter({hasText:/sugest/}).waitFor({timeout:30000});
    const beforeResize = await position('resize-area');
    await layout.locator('#resize-wrap').evaluate(el=>{el.style.paddingTop='90px';el.style.height='400px';});
    const movedField = await position('resize-area');
    assert(movedField.field.top-beforeResize.field.top>50,'resize fixture did not move the editor');
    await layout.waitForFunction(previous => {
      const badge = document.querySelector('[data-artt-overlay]')?.shadowRoot.querySelector('#badge');
      return badge && Math.abs(badge.getBoundingClientRect().top-previous)>50;
    },beforeResize.badge.top,{timeout:5000});
    assertAnchored(await position('resize-area'),'editor ResizeObserver');
    await layout.locator('#resize-area').evaluate(el=>{el.style.height='210px';});
    assertAnchored(await position('resize-area'),'editor height change');
    await layout.setViewportSize({width:800,height:620});
    await layout.waitForFunction(() => document.querySelector('[data-artt-overlay]')?.shadowRoot.querySelector('#badge')?.hidden === true);
    await layout.locator('#resize-area').scrollIntoViewIfNeeded();
    await layoutBadge.filter({hasText:/sugest/}).waitFor({state:'visible',timeout:10000});
    assertAnchored(await position('resize-area'),'native viewport resize');
    await assertCardUsable('viewport resize');
    await layout.locator('[data-artt-overlay] .suggest').filter({hasText:/^Você$/}).click();
    assert.equal(await layout.locator('#resize-area').inputValue(),'Você chegou.');
    passed.push('editor ResizeObserver and native viewport resize: badge and popup remain anchored');

    await layout.locator('#crm-open').click();
    await layout.locator('#crm-scroll').evaluate(el=>{el.scrollTop=220;});
    await layout.locator('#crm-area').fill('Voçe chegou.');
    await layoutBadge.filter({hasText:/sugest/}).waitFor({timeout:30000});
    assertAnchored(await position('crm-area','crm-toggle'),'transformed fixed CRM modal');
    await keepScreenshot(layout, 'artt-layout-crm-modal.png');
    await assertCardUsable('transformed fixed CRM modal');
    await layout.locator('#crm-area').evaluate(el=>{el.value='Texto alterado sem evento.';});
    await clickIfStillThere(layout.locator('[data-artt-overlay] .suggest').filter({hasText:/^Você$/}));
    assert.equal(await layout.locator('#crm-area').inputValue(),'Texto alterado sem evento.');
    assert.equal(await layout.locator('#nested-area').inputValue(),'Você chegou.');
    await layout.locator('#crm-modal').evaluate(el=>{el.dataset.open='false';dispatchEvent(new Event('resize'));});
    await layout.waitForFunction(() => document.querySelector('[data-artt-overlay]')?.shadowRoot.querySelector('#badge')?.hidden === true);
    const hiddenBadge = await position('crm-area','crm-toggle');
    assert.equal(hiddenBadge.display,'none','hidden CRM ancestor must remove badge from layout/hit testing');
    passed.push('transformed fixed CRM modal: toggle unobscured, stale write refused, hidden ancestor hides badge');

    await layout.locator('#dialog-open').click();
    await layout.locator('#dialog-area').fill('Voçe chegou.');
    await layoutBadge.filter({hasText:/sugest/}).waitFor({timeout:30000});
    const dialogPosition = await position('dialog-area','dialog-toggle');
    assert.equal(dialogPosition.hostInDialog,true,'overlay host must join native dialog top layer');
    assertAnchored(dialogPosition,'native dialog top layer');
    await keepScreenshot(layout, 'artt-layout-native-dialog.png');
    await assertCardUsable('native dialog top layer');
    await layout.locator('[data-artt-overlay] .suggest').filter({hasText:/^Você$/}).click();
    assert.equal(await layout.locator('#dialog-area').inputValue(),'Você chegou.');
    await layout.locator('#dialog-close').click();
    passed.push('dialog.showModal: overlay in top layer and suggestion applies to dialog field');

    await layout.locator('#fullscreen-open').click();
    const fullscreenSupported = await layout.evaluate(() => !!document.fullscreenElement);
    if (fullscreenSupported) {
      await layout.locator('#fullscreen-area').fill('Voçe chegou.');
      await layoutBadge.filter({hasText:/sugest/}).waitFor({timeout:30000});
      const fullscreenPosition = await position('fullscreen-area','fullscreen-toggle');
      assert.equal(fullscreenPosition.hostInFullscreen,true,'overlay host must join fullscreen subtree');
      assertAnchored(fullscreenPosition,'DOM fullscreen');
      await keepScreenshot(layout, 'artt-layout-fullscreen.png');
      await assertCardUsable('DOM fullscreen');
      await layout.locator('[data-artt-overlay] .suggest').filter({hasText:/^Você$/}).click();
      assert.equal(await layout.locator('#fullscreen-area').inputValue(),'Você chegou.');
      await layout.locator('#fullscreen-close').click();
      await layout.waitForFunction(() => {
        const shell = document.querySelector('#fullscreen-shell');
        const frame = document.querySelector('#frame-test');
        return !document.fullscreenElement && !shell.matches(':fullscreen') && shell.getBoundingClientRect().bottom < frame.getBoundingClientRect().top;
      });
      passed.push('DOM fullscreen: overlay in fullscreen subtree and suggestion applies');
    } else {
      passed.push('DOM fullscreen unavailable in headless Chromium; fixture uses trusted click');
    }

    // Use a new tab for iframe interaction: Chromium may retain the previous
    // tab's fullscreen top layer briefly after exitFullscreen resolves.
    await layout.close();
    const framePage = await context.newPage();
    framePage.on('pageerror', e=>errors.push(e.message));
    await framePage.goto(new URL('layout-fixture.html', process.env.ARTT_FIXTURE_URL).href);
    const frame = framePage.frameLocator('#frame-test');
    await framePage.locator('#frame-test').scrollIntoViewIfNeeded();
    await frame.locator('#frame-area').fill('Voçe chegou.');
    await frame.locator('[data-artt-overlay] #badge').filter({hasText:/sugest/}).waitFor({timeout:30000});
    await frame.locator('[data-artt-overlay] #badge').click();
    await frame.locator('[data-artt-overlay] .suggest').filter({hasText:/^Você$/}).click();
    assert.equal(await frame.locator('#frame-area').inputValue(),'Você chegou.');
    assert.equal(await framePage.locator('#dialog-area').inputValue(),'');
    passed.push('same-origin iframe: independent overlay corrects only frame textarea');
    await framePage.close();
    }

    assert.deepEqual(errors,[]);
    console.log(JSON.stringify({passed,engine:'local artt + controlled IA response'},null,2));
  } finally {
    if(context) await context.close();
    fs.rmSync(temp,{recursive:true,force:true});
  }
})().catch(error=>{console.error(error);process.exitCode=1;});
