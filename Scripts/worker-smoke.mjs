// Exercise the packaged private Chrome worker with freshly generated fictional data only.
import {randomBytes,randomUUID} from 'node:crypto';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {createInterface} from 'node:readline';
import {join} from 'node:path';
import {homedir,tmpdir} from 'node:os';
import assert from 'node:assert/strict';
const base=join(process.argv[2]||join(homedir(),'Applications/Local Vault.app'),'Contents');
const executable=join(base,'Helpers/node'),cwd=join(base,'Resources/Browser');
const p=spawn(executable,[join(cwd,'worker.mjs')],{cwd,stdio:['pipe','pipe','pipe'],
  env:{PATH:'/usr/bin:/bin:/usr/sbin:/sbin',TEMPDIR:tmpdir(),HOME:homedir(),LANG:'en_GB.UTF-8',NODE_NO_WARNINGS:'1'}});
const timer=setTimeout(()=>p.kill(),115000);
const exit=once(p,'exit');
let errors=0;
p.stderr.on('data',chunk=>{errors+=chunk.length});
const reader=createInterface({input:p.stdout})[Symbol.asyncIterator]();
const origin='https://demo.localvault.example',password=randomBytes(30).toString('hex'),username='practice@example.test';
const send=x=>p.stdin.write(JSON.stringify(x)+'\n');
async function read(){
  const row=await reader.next();
  assert.ok(!row.done&&!row.value.includes(password)&&!row.value.includes(username));
  return JSON.parse(row.value);
}
async function call(op,fields={}){
  const key=randomUUID();
  send({op,key,type:'action',...fields});
  const res=await read();
  assert.ok(res.key===key&&res.type==='actionResult'&&res.result?.state==='ready');
  return res.result;
}
try{
  send({type:'login',origin,login:{url:origin+'/sign-in',username,password},away:true});
  assert.equal((await read()).state,'signing_in');
  assert.equal((await read()).state,'ready');
  const first=await call('session_view');
  const ref=first.actions.find(x=>x.label==='View latest invoice')?.ref;assert.ok(ref);
  await call('session_action',{action:'click',ref});
  const second=await call('session_view');assert.ok(second.text.includes('Invoice total £39.40'));
  console.log('Packaged Chrome worker verified the offline practice invoice. No credential markers in replies.');
}finally{
  const began=performance.now();
  p.stdin.end();const [code]=await exit;clearTimeout(timer);
  console.log('Worker cleanup took '+Math.round(performance.now()-began)+' ms.');
  assert.equal(code,0);assert.equal(errors,0);
}
console.log('Worker exited cleanly when the owner pipe closed.');
