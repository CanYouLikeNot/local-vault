import {test} from 'node:test';
import assert from 'node:assert/strict';
import {chromium} from 'playwright-core';
import {LoginSession} from '../session.mjs';
import {randomBytes} from 'node:crypto';

const origin='https://login.orchard.example', pass=randomBytes(16).toString('hex'), name='studio@example.test';
const identity={url:origin+'/login',username:name,password:pass};
test('revocation immediately seals pending actions even during a slow context close',async()=>{
  const events=[],s=new LoginSession(()=>{});let release;
  s.state='ready';s.refs.set('old',{});s.secrets.push('fictional');
  s.ctx={async close(){events.push('context');await new Promise(ok=>{release=ok})}};
  s.browser={async close(){events.push('browser')}};
  const closing=s.close();
  assert.equal(s.close(),closing);assert.equal(s.state,'closed');
  assert.equal(s.secrets.length,0);assert.equal(s.refs.size,0);
  await assert.rejects(s.view());
  await assert.rejects(s.action({ref:'old',action:'click'}));
  await assert.rejects(s.open(identity,origin,true));
  assert.deepEqual(events,['context']);release();await closing;
  assert.deepEqual(events,['context','browser']);
  assert.equal(s.browser,undefined);assert.equal(s.ctx,undefined);
});
const form='<form method=post action="/challenge"><input name=username autocomplete=username><input name=password type=password autocomplete=current-password><button type=submit>Sign in</button></form>';
const mfa='<form method=post action="/continue"><input autocomplete=one-time-code name=otp><button type=submit>Verify</button></form>';
const find='<h1>Studio overview</h1><a href="/invoice">View newest invoice</a><button>Sign out</button><a href="/security">Security code</a><input type="search" aria-label="Find orders">';
const done='<h1>July invoice</h1><p>Balance remaining £23.50</p><p>'+name+'</p><p>'+pass+'</p><button>Sign out</button><a href="/home">Back to home</a>';
async function fixture(t,html=form){
  const messages=[],sent=[];
  const s=new LoginSession(m=>messages.push(m));
  const browser=await chromium.launch({channel:'chrome',headless:true,chromiumSandbox:true});
  s.browser=browser;t.after(()=>s.close());s.origin=origin;
  s.ctx=await browser.newContext({serviceWorkers:'block'});
  const page=s.page=await s.ctx.newPage();page.setDefaultTimeout(3000);
  await page.route('**/*',async r=>{
    const req=r.request(),u=new URL(req.url());
    if(u.origin!==origin)return r.abort();
    if(req.method()==='POST')sent.push(new URLSearchParams(req.postData()));
    const body=({'/login':html,'/challenge':mfa,'/continue':find,'/invoice':done})[u.pathname]||'';
    await r.fulfill({status:200,contentType:'text/html; charset=utf-8',body:'<!doctype html>'+body});
  });
  await page.goto(identity.url);return {s,sent,messages,page};
}
test('isolated Chrome login, challenge, invoice and redaction',async t=>{
  const {s,sent,messages}=await fixture(t);
  await assert.rejects(s.view());
  await s.enter(identity);
  assert.equal(s.state,'needs_owner');assert.equal(s.kind,'code');
  assert.equal(sent.length,1);assert.ok(sent[0].get('password')===pass);assert.ok(sent[0].get('username')===name);
  await assert.rejects(s.view());await s.supply('000000');assert.equal(s.state,'ready');
  assert.equal(sent.length,2);await assert.rejects(s.supply('000000'));
  const output=await s.view();assert.ok(output.actions.every(a=>a.label!=='Security code'));
  const ref=output.actions.find(a=>a.label==='View newest invoice').ref;
  await s.action({ref,action:'click'});
  const v=await s.view();assert.match(v.text,/Balance remaining £23\.50/);
  await assert.rejects(s.action({ref,action:'click'}));
  for(const val of [pass,name,'000000'])assert.ok(!JSON.stringify([v,output,messages]).includes(val));
  await s.close();await assert.rejects(s.view());
});
test('cross-site destination, GET password and ambiguous forms never submit',async t=>{
  const {s,sent,page}=await fixture(t,form.replace('/challenge','https://elsewhere.example/'));
  await s.enter(identity);assert.equal(s.kind,'manual');assert.equal(sent.length,0);
  await page.setContent(form.replace('method=post','method=get'));await s.enter(identity);assert.equal(sent.length,0);
  await page.setContent(form+form);await s.enter(identity);assert.equal(sent.length,0);
  await page.setContent(form.replace('type=submit','type=submit formaction="https://elsewhere.example/"'));await s.enter(identity);assert.equal(sent.length,0);
  await page.setContent(form.replace('current-password','new-password'));await s.enter(identity);assert.equal(sent.length,0);
  await assert.rejects(s.view());
});
test('URLs without a matching approved site are rejected before launch',async()=>{
  const s=new LoginSession(()=>{});
  for(const url of ['https://bad.example/','https://login.orchard.example@other.example','http://login.orchard.example/']){
    await assert.rejects(s.open({...identity,url},origin,true));assert.equal(s.browser,undefined)
  }
});

