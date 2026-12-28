// On-demand native QA run. Invoke via python3 Scripts/QA/PracticeRun.py only.
import {spawn} from 'node:child_process';
import {lstatSync,readFileSync} from 'node:fs';
import {once} from 'node:events';
import {join} from 'node:path';
import {createInterface} from 'node:readline';
import {setTimeout as wait} from 'node:timers/promises';
import {chromium} from 'playwright-core';
import {Approvals} from '../approval.mjs';
import {portalServer} from '../http.mjs';
import {fixture,origin} from './phoneFixture.mjs';
import {practiceOrigin} from '../practice.mjs';

const folder=process.argv[2];
if(!/^\/private\/tmp\/lv-fixture-[a-z0-9_-]+$/i.test(folder))throw Error('Use the isolated QA runner');
const file=join(folder,'PracticeFixture.app/Contents/MacOS/PracticeFixture');
const qa=join(folder,'qa.sock');
const requireCheck=ok=>{if(!ok)throw Error('Fixture check failed')};
function start(...args){
  const child=spawn(file,args,{stdio:['pipe','pipe','pipe']});
  const done=once(child,'exit');
  const output=createInterface({input:child.stdout})[Symbol.asyncIterator]();
  let diagnostic=0;
  child.stderr.on('data',chunk=>{diagnostic+=chunk.length});
  const write=obj=>child.stdin.write(JSON.stringify(obj)+'\n');
  const read=async()=>{const line=await output.next();requireCheck(!line.done);return line.value};
  return {read,write,child,done,async stop(){
    child.stdin.end();const [code]=await done;
    requireCheck(code===0);return diagnostic;
  }};
}
let phase='virtual test phone',step='start',browser,phone,native,client,initial;
const started=performance.now();
const deadline=setTimeout(()=>{process.exitCode=1;client?.child.kill();native?.child.kill();browser?.close()},120000);
try{
  const events=[],setup=new Approvals(origin,e=>events.push(e));
  initial=portalServer(setup);
  await new Promise(ok=>initial.listen(0,'127.0.0.1',ok));
  browser=await chromium.launch({channel:'chrome',chromiumSandbox:true,headless:true});
  const ctx=await browser.newContext({hasTouch:true,viewport:{width:390,height:844},isMobile:true,serviceWorkers:'block',offline:true});
  await fixture(ctx,initial.address().port);
  phone=await ctx.newPage();phone.setDefaultTimeout(15000);
  const cdp=await ctx.newCDPSession(phone);
  await cdp.send('WebAuthn.enable');
  await cdp.send('WebAuthn.addVirtualAuthenticator',{options:{protocol:'ctap2',transport:'internal',hasResidentKey:true,hasUserVerification:true,isUserVerified:true,automaticPresenceSimulation:true}});
  await phone.goto(setup.enrol());
  await phone.getByRole('button',{name:'Pair this iPhone'}).click();
  await phone.getByText('Check these numbers').waitFor();
  const pub=events.at(-1);
  requireCheck(pub?.type==='pairedCandidate'&&pub.code===await phone.locator('#match').textContent());
  await ctx.unrouteAll({behavior:'wait'});initial.close();initial.closeAllConnections();initial=null;
  phase='native locked editor';
  native=start();native.write({credential:pub.credential,deviceKey:pub.deviceKey,publicKey:pub.publicKey,site:pub.site});
  requireCheck(await native.read()==='LOCKED_READY');
  requireCheck(lstatSync(qa).isSocket()&&(lstatSync(qa).mode&0o777)===0o600);
  const port=Number(readFileSync(join(folder,'qa.port'),'utf8'));
  requireCheck(Number.isInteger(port)&&port>1023&&port<65536);
  await fixture(ctx,port);
  console.log('Empty native model armed with a virtual phone. Editor locked. Private QA socket active.');
  phase='stdio handshake';
  client=start('--mcp');
  let counter=0;
  const rpc=async(method,params,notification=false)=>{
    const id=++counter;
    client.write({jsonrpc:'2.0',method,params,...(notification?{}:{id})});
    if(notification)return;
    const response=JSON.parse(await client.read());
    requireCheck(response.jsonrpc==='2.0'&&response.id===id&&response.result);
    return response.result;
  };
  await rpc('initialize',{protocolVersion:'2025-11-25',clientInfo:{name:'PracticeFixture',version:'1'},capabilities:{}});
  await rpc('notifications/initialized',{},true);
  requireCheck((await rpc('tools/list',{})).tools.length===5);
  const call=async(name,args)=>{
    const data=await rpc('tools/call',{name,arguments:args});
    const value=JSON.parse(data.content[0].text);
    requireCheck(!Object.keys(value).some(k=>['password','username','key','otp','cookie'].includes(k))&&!JSON.stringify(value).includes('practice@example.test'));
    return value;
  };
  const begin=async()=>{
    step='request';
    const pending=await call('start_login',{origin:practiceOrigin,task:'Find the latest practice invoice total.'});
    step=pending.state==='pending'?'private link':'pending status';
    requireCheck(pending.state==='pending'&&pending.approval_url?.startsWith(origin+'/#request.'));
    step='pending view';
    const ref={request_id:pending.request_id};
    requireCheck((await call('session_view',ref)).state==='pending');
    step='open simulated phone';
    await phone.goto(pending.approval_url);
    step='wait for consent page';
    await phone.getByRole('button',{name:'Approve once'}).waitFor();
    step='verify website';
    requireCheck(await phone.locator('#origin').innerText()===practiceOrigin);
    step='phone interaction';
    return ref;
  };
  const until=async(ref,state)=>{
    for(let i=0;i<150;i++){
      const status=await call('login_status',ref);
      if(status.state===state)return;
      requireCheck(['pending','signing_in','ready'].includes(status.state));
      await wait(200);
    }
    throw Error();
  };
  phase='private refusal';
  const refused=await begin();
  await phone.getByRole('button',{name:'Deny'}).click();
  step='denial shown';
  await phone.getByText('Access stopped').waitFor();
  step='read after denial';
  await until(refused,'closed');requireCheck((await call('session_view',refused)).state==='closed');
  console.log('Refusal closed the first request. The MCP could not see the practice invoice.');
  phase='approval of new request';
  const ref=await begin();
  requireCheck(ref.request_id!==refused.request_id);
  await phone.getByRole('button',{name:'Approve once'}).click();
  phase='native launch and Chrome sign-in';
  await until(ref,'ready');
  await phone.getByText('Ready for Codex').waitFor();
  phase='task and invoice';
  const page=await call('session_view',ref);
  const action=page.actions.find(a=>a.label==='View latest invoice');
  requireCheck(action?.ref&&action.action==='click');
  requireCheck((await call('session_action',{...ref,ref:action.ref,action:'click'})).refresh);
  const result=await call('session_view',ref);
  requireCheck(result.text.includes('Invoice total £39.40'));
  console.log('Fresh phone approval reached the native model. MCP read the offline Chrome invoice total of £39.40.');
  phase='revocation from phone';
  await phone.getByRole('button',{name:'Stop session'}).click();
  await phone.getByText('Access stopped').waitFor();
  await until(ref,'closed');
  requireCheck((await call('session_view',ref)).state==='closed');
  requireCheck((await call('end_session',ref)).state==='closed');
  phase='shutdown';
  requireCheck(await client.stop()===0);
  await wait(450);
  native.write({done:true});requireCheck(await native.read()==='LOCKED_CLOSED');
  await native.stop();
  console.log('Phone Stop revoked access. Final view refused. Editor stayed locked and test supervisor exited.');
}catch(error){
  const kind=error?.name==='TimeoutError'?'timeout':'check';
  console.error('Failed during '+phase+' ('+step+', '+kind+', '+Math.round(performance.now()-started)+' ms). No phone or account data logged.');
  process.exitCode=1;
}finally{
  clearTimeout(deadline);
  if(initial){initial.close();initial.closeAllConnections()}
  for(const app of [client,native])if(app&&app.child.exitCode===null){
    app.child.stdin.end();await Promise.race([app.done,wait(2000)]);
    if(app.child.exitCode===null)app.child.kill();
  }
  await browser?.close();
}
