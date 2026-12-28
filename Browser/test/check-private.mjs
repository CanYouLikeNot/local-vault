// On-demand self-test of the real private HTTPS origin. Uses a temporary virtual authenticator.
// No sign-in worker, owner data, real passkey or public endpoint is used.
import {privatePortal} from '../http.mjs';
import {token} from '../approval.mjs';
import {practiceOrigin} from '../practice.mjs';
import {chromium} from 'playwright-core';
import {isDeepStrictEqual} from 'node:util';
import {randomUUID} from 'node:crypto';
import {execFileSync} from 'node:child_process';
const cmd='/Applications/Tailscale.app/Contents/MacOS/tailscale';
const config=()=>JSON.parse(execFileSync(cmd,['serve','status','--json'],{env:{...process.env,TAILSCALE_BE_CLI:'1'},timeout:5000,encoding:'utf8',stdio:['ignore','pipe','ignore']}));
// Exercise the same non-terminal launch as the signed app, even from an interactive shell.
for(const k of ['TAILSCALE_BE_CLI','TERM','TERM_PROGRAM','SHLVL','PS1'])delete process.env[k];
const original=config();
let portal,browser,phase='private HTTPS';
const expect=val=>{if(!val)throw Error()};
try{
  const events=[];
  portal=await privatePortal(e=>events.push(e));
  const url=portal.approvals.site,host=new URL(url).host;
  const state=config(),branches=[state,...Object.values(state.Foreground||{})];
  expect(branches.some(x=>x.TCP?.[9843]?.HTTPS===true)&&!branches.some(x=>x.AllowFunnel?.[host]));
  const response=await fetch(url+'/',{redirect:'error',signal:AbortSignal.timeout(10000)});
  expect(response.status===200&&response.headers.get('cache-control')==='no-store');
  expect((await response.text()).includes('<title>Local Vault</title>'));
  console.log('Private HTTPS 200, no-store. No public listener for the approval site.');
  phase='virtual phone';
  browser=await chromium.launch({channel:'chrome',headless:true,chromiumSandbox:true});
  const ctx=await browser.newContext({viewport:{width:375,height:812},isMobile:true,hasTouch:true,serviceWorkers:'block'});
  await ctx.route('**/*',r=>new URL(r.request().url()).origin===url?r.continue():r.abort());
  const page=await ctx.newPage();page.setDefaultTimeout(10000);
  const cdp=await ctx.newCDPSession(page);
  await cdp.send('WebAuthn.enable');
  await cdp.send('WebAuthn.addVirtualAuthenticator',{options:{protocol:'ctap2',transport:'internal',hasResidentKey:true,hasUserVerification:true,isUserVerified:true,automaticPresenceSimulation:true}});
  phase='synthetic registration';
  await page.goto(portal.approvals.enrol());
  await page.getByRole('button',{name:'Pair this iPhone'}).click();
  await page.getByText('Check these numbers').waitFor();
  expect(events.at(-1).type==='pairedCandidate'&&events.at(-1).code===await page.locator('#match').innerText());
  portal.approvals.configure(events.at(-1));
  console.log('Registration through private Serve matched the virtual phone.');
  phase='decision and refusal';
  for(const allow of [false,true]){
    const request={id:randomUUID(),origin:practiceOrigin,alias:'Practice',task:'Check the fictional practice invoice.'};
    const details={request,account:request.alias,factors:[],revision:randomUUID(),nonce:token(),purpose:'LocalVault.approve.v1',expires:Math.floor(Date.now()/1000)+120,maxMinutes:15};
    const link=portal.approvals.start(Buffer.from(JSON.stringify(details)).toString('base64url'));
    await page.goto(link);
    await page.getByRole('button',{name:allow?'Approve once':'Deny'}).click();
    await page.getByText(allow?'Signing in…':'Access stopped').waitFor();
    expect(events.at(-1).type===(allow?'phoneApproved':'phoneStopped')&&events.at(-1).id===request.id);
    portal.approvals.progress(request.id,'closed');
  }
  console.log('Private HTTPS refusal and verified test approval passed. No credential store or account opened.');
}catch{
  console.log('Unable to verify',phase);process.exitCode=1;
}finally{
  portal?.stop();
  if(browser)await browser.close().catch(()=>{});
  for(let i=0;i<30&&!isDeepStrictEqual(original,config());i++)await new Promise(resolve=>setTimeout(resolve,500));
  const end=config(),same=isDeepStrictEqual(original,end);
  console.log('Initial Serve settings restored',same,'Temporary route absent',!JSON.stringify(end).includes(':9843'));
  if(!same)process.exitCode=1;
}
