import test from 'node:test';
import assert from 'node:assert/strict';
import {chromium} from 'playwright-core';
import {execFileSync,spawn} from 'node:child_process';
import {createInterface} from 'node:readline';
import {once} from 'node:events';
import {mkdirSync,readdirSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import path from 'node:path';
import {Approvals} from '../approval.mjs';
import {portalServer} from '../http.mjs';
import {Coordinator} from '../gateway.mjs';
import {LoginSession} from '../session.mjs';
import {fixture,origin} from './phoneFixture.mjs';

const base=fileURLToPath(new URL('../../',import.meta.url));
const host='https://login.orchard.example';
class Invoice extends LoginSession{
  async navigate(url){
    this.signals=[];
    await this.page.route('**/*',async route=>{
      const q=route.request(),u=new URL(q.url());
      if(u.origin!==host)return route.abort();
      const data=new URLSearchParams(q.postData()||'');
      if(q.method()==='POST')this.signals.push(data);
      const body={
        '/sign-in':'<form action="/auth" method="POST"><input autocomplete="username" name="username"><input type="password" autocomplete="current-password" name="password"><button>Sign in</button></form>',
        '/auth':'<h1>Use your authenticator app</h1><form action="/home" method="POST"><input name="totp" autocomplete="one-time-code"><button>Continue</button></form>',
        '/home':'<h1>Workspace</h1><a href="/invoice">Read fictional invoice</a><button>Log out</button>',
        '/invoice':'<h1>Invoice</h1><p>Illustrative total £39.40</p><button>Log out</button>'
      }[u.pathname];
      if(!body)return route.abort();
      return route.fulfill({contentType:'text/html; charset=utf-8',body:'<!doctype html>'+body});
    });
    return super.navigate(url);
  }
}
// Build the fixture before starting the 60-second browser scenario. Under load,
// compiler scheduling must not consume the phone interaction deadline.
const executable=path.join(base,'.build','approval-interop'),src=path.join(base,'Sources','VaultCore');
mkdirSync(path.join(base,'.build'),{recursive:true});
execFileSync('/usr/bin/swiftc',['-parse-as-library',...readdirSync(src).filter(x=>x.endsWith('.swift')).map(x=>path.join(src,x)),path.join(base,'Scripts/QA/ApprovalInterop.swift'),'-o',executable]);

for(const review of [false,true])test((review?'Phone-only import':'Confirmed site')+', private choice, automatic TOTP, invoice, stop and refusal',{timeout:60000}, async t=>{
  const native=spawn(executable,[],{stdio:['pipe','pipe','ignore']});
  t.after(()=>{if(native.exitCode===null)native.kill()});
  const finished=once(native,'exit');
  const reader=createInterface({input:native.stdout})[Symbol.asyncIterator]();
  const roundTrip=async value=>{
    native.stdin.write(JSON.stringify(value)+'\n');
    const row=await reader.next();assert.equal(row.done,false);
    return JSON.parse(row.value);
  };
  const messages=[],peer={},replies=[];
  const gateway=new Coordinator(m=>messages.push(m));
  const app=new Approvals(origin,evt=>gateway.fromPhone(evt));
  gateway.portal={approvals:app,stop:()=>app.clear()};
  t.after(()=>gateway.disable());
  const server=portalServer(app);await new Promise(ok=>server.listen(0,'127.0.0.1',ok));
  t.after(()=>{server.close();server.closeAllConnections()});
  const browser=await chromium.launch({channel:'chrome',headless:true,chromiumSandbox:true});
  t.after(()=>browser.close());
  const ctx=await browser.newContext({viewport:{width:393,height:852},isMobile:true,hasTouch:true});
  await fixture(ctx,server.address().port);
  const phone=await ctx.newPage();phone.setDefaultTimeout(10000);
  const cdp=await ctx.newCDPSession(phone);
  await cdp.send('WebAuthn.enable');
  await cdp.send('WebAuthn.addVirtualAuthenticator',{options:{protocol:'ctap2',transport:'internal',hasResidentKey:true,hasUserVerification:true,isUserVerified:true,automaticPresenceSimulation:true}});
  await phone.goto(app.enrol());await phone.getByRole('button',{name:'Pair this iPhone'}).click();
  await phone.getByText('Check these numbers').waitFor();
  const candidate=messages.at(-1);
  assert.equal(candidate.type,'pairedCandidate');app.configure(candidate);
  const call=(tool,args)=>gateway.call(peer,tool,args,x=>replies.push(x));
  const request={origin:host,task:'Read the latest fictional invoice.'};
  call('start_login',request);
  const id=messages.at(-1).id,ref={request_id:id};
  const {choices}=await roundTrip({device:candidate.deviceKey,id,review});
  assert.equal(choices.length,2);
  gateway.receive({id,type:'challenge',choices});
  const link=replies.at(-1).approval_url;
  assert.ok(link.startsWith(origin+'/#request.'));
  call('session_view',ref);assert.equal(replies.at(-1).state,'pending');
  await phone.goto(link);
  const chooser=phone.getByLabel('Choose your account');
  await chooser.waitFor();
  const approve=phone.getByRole('button',{name:'Approve once'});
  assert.equal(await approve.isVisible(),false);
  await chooser.selectOption({label:review?'Google login 1':'Studio'});
  if(review)await phone.getByText('Check this website').waitFor();
  assert.ok((await phone.locator('#methods').innerText()).includes('Local TOTP'));
  assert.equal(await phone.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
  mkdirSync(path.join(base,'artifacts'),{recursive:true});
  await phone.screenshot({path:path.join(base,'artifacts',review?'phone-import-choice.png':'phone-choice.png'),fullPage:true});
  await approve.click();await phone.getByText('Signing in…').waitFor();
  const event=messages.at(-1);
  assert.equal(event.type,'phoneApproved');assert.equal(event.choice,1);
  const {login,code}=await roundTrip(event);native.stdin.end();
  assert.equal((await finished)[0],0);
  gateway.receive({type:'running',id});
  const chrome=new Invoice(m=>{
    if(m.kind==='code')assert.equal(m.codeHint,'totp');
    else gateway.receive({...m,id});
  });
  t.after(()=>chrome.close());
  await chrome.open(login,host,true);
  assert.equal(chrome.kind,'code');
  assert.ok(chrome.signals[0].get('password')===login.password);
  assert.ok(chrome.signals[0].get('username')==='studio@example.test');
  await chrome.supply(code);assert.equal(chrome.state,'ready');
  assert.ok(chrome.signals[1].get('totp')===code);
  const use=async (op,fields={})=>{
    call(op,{...ref,...fields});
    const q=messages.at(-1);assert.equal(q.type,'action');
    const result=op==='session_view'?await chrome.view():await chrome.action(q);
    gateway.receive({type:'actionResult',id,key:q.key,result});
    return replies.at(-1);
  };
  const page=await use('session_view');
  await use('session_action',{action:'click',ref:page.actions.find(a=>a.label==='Read fictional invoice').ref});
  assert.match((await use('session_view')).text,/Illustrative total £39\.40/);
  await phone.getByText('Ready for Codex').waitFor();
  await phone.getByRole('button',{name:'Stop session'}).click();await phone.getByText('Access stopped').waitFor();
  assert.equal(messages.at(-1).type,'cancel');await chrome.close();
  call('session_view',ref);assert.equal(replies.at(-1).state,'closed');
  for(const value of [code,login.username,login.password,'Studio','Personal','Google login 1','Private directions'])assert.ok(!JSON.stringify(replies).includes(value));
  call('start_login',request);
  const second=messages.at(-1).id;
  gateway.receive({type:'challenge',id:second,choices});
  assert.equal(replies.at(-1).state,'failed');
});
