'use strict';
(() => {
const el=id=>document.getElementById(id);
const dec=new TextDecoder(),enc=new TextEncoder(),algorithm={name:'ECDSA',namedCurve:'P-256'};
const pack=buf=>btoa(String.fromCharCode(...new Uint8Array(buf))).replaceAll('+','-').replaceAll('/','_').replace(/=+$/,'');
function bytes(raw){const b=raw.replaceAll('_','/').replaceAll('-','+');return Uint8Array.from(atob(b+'='.repeat((4-b.length%4)%4)),x=>x.charCodeAt(0))}
const [flow,tag]=location.hash.slice(1).split('.');
let keyPair,view=null,poll=null,timer=null,busy=false,lastState=null;
const show=(id,visible)=>{el(id).hidden=!visible};
const put=(id,text)=>{el(id).textContent=text||''};
function heading(k,h,d){put('eyebrow',k);put('headline',h);put('detail',d)}
function reset(){
  clearTimeout(poll);clearInterval(timer);
  for(const id of ['allow','deny','pairing','codeBox','record','chooser'])show(id,false);
  el('account').replaceChildren();
  put('timer','');put('error','');el('code').value='';
}
function fail(){reset();heading('Access paused','Unavailable here','From a chat preview, open the link in the browser you paired on your iPhone. Check Tailscale is connected. If the link has expired, ask for a new one.');}
async function storage(key,value) {
  return new Promise((resolve,reject)=>{
    const r=indexedDB.open('LocalVaultPhone',1);
    r.onupgradeneeded=()=>r.result.createObjectStore('keys');
    r.onerror=()=>reject(Error());
    r.onsuccess=()=>{
      const db=r.result,tx=db.transaction('keys',value?'readwrite':'readonly'),store=tx.objectStore('keys');
      const op=value?store.put(value,key):store.get(key);
      tx.oncomplete=()=>{resolve(op.result);db.close()};
      tx.onerror=tx.onabort=()=>reject(Error());
    };
  });
}
async function post(op,params={}){
  const r=await fetch('/api',{method:'POST',credentials:'omit',cache:'no-store',referrerPolicy:'no-referrer',headers:{'Content-Type':'application/json'},body:JSON.stringify({op,token:tag,...params})});
  if(!r.ok)throw Error();return r.json();
}
async function sign(message){
  const data=typeof message==='string'?enc.encode(message):message;
  return pack(await crypto.subtle.sign({name:'ECDSA',hash:'SHA-256'},keyPair.privateKey,data));
}
async function ask(op,params={}){
  const {nonce}=await post('hello');
  const identity=await sign('LocalVault.access.v1:'+tag+':'+nonce+':'+op);
  return post(op,{hello:nonce,identity,...params});
}
async function run(fn){
  if(busy)return;
  busy=true;el('allow').disabled=el('deny').disabled=el('account').disabled=true;put('error','');
  try{await fn()}catch(e){
    if(e.name==='NotAllowedError'||e.name==='AbortError')put('error','Verification was cancelled. No access granted.');
    else fail();
  }finally{busy=false;el('allow').disabled=el('deny').disabled=el('account').disabled=false}
}
function mainButton(text,fn){put('allow',text);show('allow',true);el('allow').onclick=()=>run(fn)}
function stopButton(text){
  show('deny',true);put('deny',text);
  el('deny').onclick=()=>run(async()=>{await ask('stop');reset();heading('Ended','Access stopped','This link cannot start another session.')});
}
async function pair(){
  const {options}=await post('setup');
  keyPair=await storage('approval');
  if(!keyPair){keyPair=await crypto.subtle.generateKey(algorithm,false,['sign','verify']);await storage('approval',keyPair)}
  const point=pack(await crypto.subtle.exportKey('raw',keyPair.publicKey));
  heading('One-time setup','Pair this iPhone','Use your normal browser outside the chat preview. Create a passkey, then compare the number shown here with the one on your Mac.');
  mainButton('Pair this iPhone',async()=>{
    const registration=await SimpleWebAuthnBrowser.startRegistration({optionsJSON:options});
    const proof=await sign('LocalVault.pair.v1:'+options.challenge);
    const {code}=await post('enrol',{registration,deviceKey:point,proof});
    reset();heading('Confirm on your Mac','Check these numbers','Approve the pairing on your Mac only if the numbers match. You can then close this page.');
    show('pairing',true);put('match',code);
  });
}
function soon(){clearTimeout(poll);poll=setTimeout(()=>{if(!busy)run(refresh);else soon()},2200)}
async function refresh(){
  const next=await ask('read');
  if(next.state===lastState&&view?.ownerNonce===next.ownerNonce&&next.state!=='pending'){soon();return}
  view=next;lastState=next.state;reset();
  const data=JSON.parse(dec.decode(bytes(view.details)));
  if(data.purpose!=='LocalVault.approve.v1')return fail();
  if(['denied','closed','failed','expired'].includes(view.state)){
    heading('Session ended','Access has ended','The request is closed. Ask Codex for a new request if needed.');return;
  }
  show('record',true);
  put('origin',data.request.origin);put('alias',data.account);put('task',data.request.task);
  put('methods',['Password',...data.factors].join(' · '));
  put('duration','One task · up to '+data.maxMinutes+' minutes');
  stopButton(view.state==='pending'?'Deny':'Stop session');
  if(view.state==='pending'&&(view.options||view.accounts)){
    function explain(item){
      if(item?.confirmWebsite===true){
        heading('Sign-in request','Check this website','Approve only if you recognise the exact address, login and task. This sign-in may allow other actions on the site.');
      }else{
        heading('Sign-in request','Allow this sign-in?','Check the website, account and task. The site may allow more than this task requires.');
      }
    }
    explain(view.accounts?null:data);
    if(view.accounts){
      show('chooser',true);show('allow',false);
      put('alias','');put('methods','Select an account first.');
      const chooser=el('account');
      chooser.append(new Option('Select an account…',''));
      const items=view.accounts.map(({details})=>JSON.parse(dec.decode(bytes(details))));
      items.forEach((item,i)=>chooser.append(new Option(item.account,String(i))));
      chooser.onchange=()=>{
        const chosen=chooser.value===''?null:items[Number(chooser.value)];
        explain(chosen);
        put('alias','');
        put('methods',chosen?['Password',...chosen.factors].join(' · '):'Select an account first.');
        show('allow',Boolean(chosen));
      };
    }
    const tick=()=>{const s=Math.ceil(data.expires-Date.now()/1000);if(s<=0)return fail();put('timer','Request expires in '+s+' seconds')};
    timer=setInterval(tick,1000);tick();
    mainButton('Approve once',async()=>{
      if(view.accounts&&el('account').value==='')return;
      const choice=view.accounts?Number(el('account').value):0;
      const selected=view.accounts?view.accounts[choice]:view;
      const assertion=await SimpleWebAuthnBrowser.startAuthentication({optionsJSON:selected.options});
      const signature=await sign(bytes(selected.details));
      await ask('approve',{assertion,signature,choice});reset();
      heading('Approved','Signing in…','Your password stays on the Mac. Keep this tab for progress and any second step.');soon();
    });
    if(view.accounts)show('allow',false);
  }else if(view.state==='pending'){
    fail();
  }else if(view.state==='ready'){
    heading('Approved','Ready for Codex','Return to Codex to continue. You can stop access here at any time.');soon();
  }else if(view.state==='needs_owner'&&view.kind==='code'){
    heading('Second step','Enter the one-time code','Only for the site shown below. The code goes privately to the Mac, never to Codex.');
    show('codeBox',true);
    mainButton('Use code on this site',async()=>{
      const code=el('code').value;el('code').value='';
      if(!/^[0-9]{4,10}$/.test(code)){put('error','Check the number of digits.');return}
      const signature=await sign('LocalVault.code.v1:'+view.ownerNonce+':'+code);
      await ask('code',{signature,code});lastState=null;await refresh();
    });
    soon();
  }else if(view.state==='needs_owner'&&view.kind==='confirm'){
    heading('Check your device','Complete the approval','Only confirm the matching notification for this site, then ask the Mac to check the result.');
    mainButton('Check sign-in',async()=>{
      const signature=await sign('LocalVault.confirm.v1:'+view.ownerNonce);
      await ask('confirm',{signature});lastState=null;await refresh();
    });soon();
  }else if(view.state==='needs_owner'){
    heading('Manual step','A local sign-in is needed','Stop this session and try a visible sign-in on the Mac with Away mode off. This page cannot complete the site’s extra step.');soon();
  }else{
    heading('Approved','Signing in…','Your password stays on the Mac. Keep this tab open for any second step.');soon();
  }
}
window.addEventListener('pagehide',()=>{el('code').value='';clearInterval(timer);clearTimeout(poll)});
window.addEventListener('pageshow',e=>{if(e.persisted)location.reload()});
window.addEventListener('hashchange',()=>location.reload());
if(!tag||!/^[A-Za-z0-9_-]{43}$/.test(tag)||!window.isSecureContext||!window.PublicKeyCredential){fail();return}
if(flow==='pair')run(pair);
else if(flow==='request')run(async()=>{keyPair=await storage('approval');if(!keyPair)throw Error();await refresh()});
else fail();
})();
