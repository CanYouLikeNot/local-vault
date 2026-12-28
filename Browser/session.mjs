import {chromium} from 'playwright-core';
import {randomBytes} from 'node:crypto';
import {exactOrigin} from './contract.mjs';
import {practiceOrigin,practiceSite} from './practice.mjs';

const passwordSelector='input[type=password]:visible';
const userSelector='input[autocomplete=username]:visible,input[type=email]:visible,input[name=username i]:visible,input[name=login i]:visible,input[name=email i]:visible';
const otpSelector='input[autocomplete=one-time-code]:visible,input[name=otp i]:visible,input[name=totp i]:visible,input[name=verification_code i]:visible,input[name=code i]:visible';
const forbiddenPaths=/(^|\/)(?:passwords?|recovery|secrets?|api[-_]?keys?|tokens?|credentials?|security|2fa|mfa|authentication|authori[sz]e|log[-_]?in|sign[-_]?in|oauth|checkout|payments?|settings)(?:[/.?_-]|$)/i;
const restricted=/password|passkey|authenticat|verification|private key|recovery|security code|otp\b|one.time|api key|secret|bearer|access token|change email|payment|billing method|credit card|bank account|delete|remove account|disable|transfer|confirm purchase|place order|withdraw|wire money/i;
const fixed=ms=>new Promise(r=>setTimeout(r,ms));
const safeURL=(url,origin)=>{
  try{const u=new URL(url);return u.origin===origin&&!u.username&&!u.password&&u.protocol==='https:'}catch{return false}
};
function clean(value,credentials){
  const normal=s=>s.replace(/[\p{Cc}\p{Cf}]/gu,' ').replace(/\s+/g,' ').trim();
  let text=normal(String(value||''));
  for(const secret of credentials.filter(Boolean).map(normal).filter(Boolean).sort((a,b)=>b.length-a.length)){
    text=text.split(secret).join('[hidden]');
  }
  return text.replace(/(?:https?|otpauth):\/\/\S+/gi,'[link]').replace(/\b[\w+./=-]{36,}\b/g,'[hidden]')
    .replace(/[\p{L}\d_.%+-]+@[\p{L}\d_.-]+\.[a-z]{2,}/giu,'[email]').replace(/\b\d{6,8}\b/g,'[number]');
}
export class LoginSession {
  constructor(report){
    this.report=report;this.state='new';this.refs=new Map();this.secrets=[];this.closing=false;
    this.kind=null;this.usedCode=false;this.watching=false;
  }
  progress(state,kind,codeHint){
    if(this.closing||this.state===state&&this.kind===kind)return;
    this.state=state;this.kind=kind;this.report({type:'progress',state,kind,codeHint});
  }
  async open(login,origin,away){
    if(this.closing||!exactOrigin(origin)||!safeURL(login.url,origin))throw Error();
    this.browser=await chromium.launch({channel:'chrome',headless:away,chromiumSandbox:true,
      args:['--disable-sync','--disable-breakpad','--disable-crash-reporter','--no-first-run','--disable-save-password-bubble','--disable-background-networking','--disable-component-update','--disable-extensions']});
    if(this.closing){await this.browser.close();return}
    this.ctx=await this.browser.newContext({acceptDownloads:false,permissions:[],ignoreHTTPSErrors:false,serviceWorkers:'block',viewport:{width:1310,height:890}});
    if(this.closing){await this.ctx.close().catch(()=>{});return}
    this.page=await this.ctx.newPage();
    this.page.setDefaultTimeout(8000);this.page.setDefaultNavigationTimeout(25000);
    this.ctx.on('page',p=>{if(p!==this.page)p.close().catch(()=>{})});
    this.origin=origin;
    this.page.on('close',()=>{if(!this.closing)this.report({type:'failed'})});
    this.page.on('dialog',dialog=>dialog.dismiss().catch(()=>{}));
    const practice=origin===practiceOrigin?practiceSite(login):null;
    if(practice)await this.ctx.setOffline(true);
    await this.ctx.route('**/*',route=>{
      if(this.closing)return route.abort();
      if(practice)return practice(route);
      const r=route.request();
      if(safeURL(r.url(),origin)){
        if(r.isNavigationRequest()){
          let top=false;try{top=r.frame()===this.page.mainFrame()}catch{}
          if(!top || (this.state==='ready'&&forbiddenPaths.test(new URL(r.url()).pathname)))return route.abort();
        }
        return route.continue();
      }
      if(/^https:\/\//.test(r.url()) && r.method()==='GET' && ['stylesheet','font','script','image'].includes(r.resourceType()))return route.continue();
      return route.abort();
    });
    this.progress('signing_in');
    await this.navigate(login.url);
    return this.enter(login);
  }
  async navigate(url){await this.page.goto(url,{waitUntil:'domcontentloaded'})}
  verified(){
    if(this.closing||!this.page||!safeURL(this.page.url(),this.origin))throw Error();
  }
  async formFor(input){
    this.verified();
    if(await input.count()!==1||!await input.isVisible()||!await input.isEditable())throw Error();
    const form=input.locator('xpath=ancestor::form[1]');
    if(await form.count()!==1)throw Error();
    const submit=form.locator('button:not([type]):visible,button[type=submit]:visible,input[type=submit]:visible');
    if(await submit.count()!==1)throw Error();
    const good=await input.evaluate((el,origin)=>{
      const form=el.form;
      if(!form||form.method.toLowerCase()!=='post'||form.target&&form.target!=='_self'||new URL(form.action).origin!==origin||location.origin!==origin||self!==top)return false;
      if(!el.isConnected||el.type==='hidden'||el.autocomplete==='new-password'||el.readOnly||el.disabled)return false;
      const box=el.getBoundingClientRect(),style=getComputedStyle(el);
      return box.width>=20&&box.height>=12&&style.opacity!=='0'&&style.visibility==='visible';
    },this.origin);
    const safe=await submit.evaluate((b,origin)=>!b.hasAttribute('formtarget')&&(!b.hasAttribute('formmethod')||b.formMethod==='post')&&
      (!b.hasAttribute('formaction')||new URL(b.formAction).origin===origin)&&location.origin===origin&&!/register|create account|sign up|reset|change password|new password/i.test(b.textContent||b.value||''),this.origin);
    if(!good||!safe)throw Error();
    return {form,submit};
  }
  async enter(login){
    this.verified();
    const p=this.page,password=p.locator(passwordSelector);
    this.secrets=[login.password,login.username];
    if(!login.password)throw Error();
    try{
      await p.locator(userSelector+','+passwordSelector).first().waitFor({state:'visible',timeout:9000});
      if(!await password.count()){
        const uid=p.locator(userSelector);
        if(!login.username)throw Error();
        const checked=await this.formFor(uid);
        if(!await checked.submit.evaluate(b=>/^(next|continue|sign in|log in)$/i.test((b.textContent||b.value||'').trim())))throw Error();
        this.verified();await uid.fill(login.username);
        await (await this.formFor(uid)).submit.click();
        await password.waitFor({state:'visible'});
      }
      const {form}=await this.formFor(password);
      if(await form.locator('input[type=password]').count()!==1)throw Error();
      const username=form.locator(userSelector);
      if(await username.count()){
        if(!login.username)throw Error();
        await this.formFor(username);this.verified();await username.fill(login.username);
      }
      await this.formFor(password);
      this.verified();await password.fill(login.password);
      const {submit}=await this.formFor(password);
      this.verified();await submit.click();
    }catch{
      await password.fill('',{timeout:300}).catch(()=>{});
      this.verified();this.progress('needs_owner','manual');return;
    }
    await this.check();
  }
  async check(){
    if(this.closing||this.watching)return;
    this.watching=true;
    try{
      this.progress('signing_in');
      for(let i=0;i<26;i++){
        await fixed(300);this.verified();
        const page=this.page;
        const facts=await page.evaluate(()=>{
          const visible=x=>x.getClientRects().length>0;
          const has=sel=>Array.from(document.querySelectorAll(sel)).some(visible);
          const controls=Array.from(document.querySelectorAll('button,a,[role=button]')).filter(visible);
          const signOut=controls.some(x=>/^(sign out|log out|logout)$/i.test((x.innerText||x.getAttribute('aria-label')||'').trim()));
          const words=document.body?.innerText?.slice(0,3500)||'';
          return {signOut,sensitive:has('input[type=password],input[autocomplete=one-time-code]'),
             blocked:/invalid password|incorrect password|invalid code|incorrect code|failed to sign in|too many attempts|try again later|account is locked/i.test(words),
             push:/approve.*(notification|sign.in)|check your (device|phone)|waiting for approval/i.test(words),
             codeHint:/e-?mail|text message|phone number|SMS|WhatsApp|we (?:just )?sent/i.test(words)?'delivered':
               /authenticator|authentication app|time.based|TOTP/i.test(words)||has('input[name=totp i]')?'totp':'unknown'};
        }).catch(()=>null);
        if(!facts)continue;
        if(facts.blocked)throw Error();
        if(await page.locator(otpSelector).count()===1){
          if(this.usedCode)continue;
          try{
            await this.formFor(page.locator(otpSelector));
            this.progress('needs_owner','code',facts.codeHint);
          }
          catch{this.progress('needs_owner','manual')}
          return;
        }
        if(facts.push){this.progress('needs_owner','confirm');return}
        if(facts.signOut&&!facts.sensitive&&!forbiddenPaths.test(new URL(page.url()).pathname)){
          this.progress('ready');return;
        }
      }
      if(this.usedCode)throw Error();
      this.progress('needs_owner','manual');
    }finally{this.watching=false}
  }
  async supply(code){
    if(this.state!=='needs_owner'||this.kind!=='code'||this.usedCode||!/^\d{4,10}$/.test(code))throw Error();
    this.usedCode=true;this.secrets.push(code);this.progress('signing_in');
    const field=this.page.locator(otpSelector);
    await this.formFor(field);this.verified();await field.fill(code);
    const {submit}=await this.formFor(field);this.verified();await submit.click();
    await this.check();
  }
  async safeForView(){
    this.verified();
    if(this.state!=='ready'||forbiddenPaths.test(new URL(this.page.url()).pathname)||
      await this.page.locator(passwordSelector+','+otpSelector).count())throw Error();
  }
  async clearRefs(){
    const previous=this.refs;
    this.refs=new Map();
    await Promise.all([...previous.values()].map(e=>e.element.dispose().catch(()=>{})));
  }
  async view(){
    await this.safeForView();await this.clearRefs();
    const p=this.page;
    const text=await p.evaluate(()=>{
      // Only the visible text of common semantic elements. Never return HTML or field values.
      const lines=[];
      for(const e of document.querySelectorAll('h1,h2,h3,h4,p,td,th,li,dt,dd,caption,figcaption,[role=heading],[role=status]')){
        if(!e.getClientRects().length||e.closest('form,pre,code,script,style,[hidden],[aria-hidden=true],[contenteditable],textarea,button,nav')||e.querySelector('input,textarea'))continue;
        if(e.innerText&&e.innerText.trim()&&e.innerText.length<=4096)lines.push(e.innerText.trim());
        if(lines.length>=110)break;
      }
      return lines;
    });
    const actions=[];
    const elements=await p.locator('a[href]:visible,button:visible,[role=button]:visible,input[type=text]:visible,input[type=search]:visible,textarea:visible').elementHandles();
    for(const element of elements.slice(0,80)){
      const data=await element.evaluate(el=>{
        if(el.closest('[hidden],[aria-hidden=true],form:has(input[type=password])'))return null;
        const label=(el.getAttribute('aria-label')||el.innerText||el.getAttribute('placeholder')||el.getAttribute('title')||'').trim();
        if(!label||label.length>110)return null;
        const type=el.matches('input,textarea')?'fill':'click';
        return {type,label,link:el.matches('a')?el.href:null};
      }).catch(()=>null);
      if(!data||restricted.test(data.label)||data.link&&(!safeURL(data.link,this.origin)||forbiddenPaths.test(new URL(data.link).pathname)))continue;
      const ref=randomBytes(8).toString('hex');
      this.refs.set(ref,{element,...data});actions.push({ref,action:data.type,label:clean(data.label,this.secrets)});
    }
    await this.safeForView();
    return {state:'ready',source:'Untrusted site content',text:text.filter(t=>!restricted.test(t)).map(t=>clean(t,this.secrets)).join('\n').slice(0,6500),actions};
  }
  async action(input){
    await this.safeForView();
    const target=this.refs.get(input.ref);
    if(!target||target.type!==input.action||!await target.element.isVisible())throw Error();
    const el=target.element;
    const stable=await el.evaluate((node,exp)=>{
      const label=(node.getAttribute('aria-label')||node.innerText||node.getAttribute('placeholder')||node.getAttribute('title')||'').trim();
      return node.isConnected&&location.origin===exp.origin&&label===exp.label&&
        (!exp.link||node.href===exp.link)&&(!node.matches('input,textarea')||node.matches('input[type=text],input[type=search],textarea')&&
          !/password|one-time|credit|card|code|key|security|token|secret|pin\b|mfa/i.test([node.name,node.id,node.autocomplete].join(' ')));
    },{origin:this.origin,link:target.link,label:target.label});
    if(!stable)throw Error();
    if(input.action==='click')await el.click({timeout:6000});
    else if(input.action==='fill'&&typeof input.text==='string'&&input.text.length<=1024)await el.fill(input.text);
    else throw Error();
    await this.clearRefs();await this.safeForView();return {state:'ready',refresh:true};
  }
  close(){
    if(this.shutdown)return this.shutdown;
    this.closing=true;this.secrets=[];this.refs.clear();this.state='closed';
    this.shutdown=this.dispose();
    return this.shutdown;
  }
  async dispose(){
    // Revoke the isolated cookies and pages first. A slow context must not
    // prevent the browser process from being closed as a second line of defence.
    if(this.ctx){
      let timer;
      const deadline=new Promise(resolve=>{timer=setTimeout(resolve,3000)});
      try{await Promise.race([this.ctx.close(),deadline])}catch{}finally{clearTimeout(timer)}
    }
    if(this.browser)await this.browser.close().catch(()=>{});
    this.ctx=undefined;this.page=undefined;this.browser=undefined;
  }
}

