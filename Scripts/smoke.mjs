// Run only against a fresh, empty test installation. No credentials or approval required.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {createInterface} from 'node:readline';
import {access,lstat} from 'node:fs/promises';
import {homedir} from 'node:os';
import path from 'node:path';
import {socketPath} from '../Browser/contract.mjs';

const app=process.argv[2]||path.join(homedir(),'Applications/Local Vault.app');
const main=path.join(app,'Contents/MacOS/LocalVault');
await access(main);
await assert.rejects(access(path.join(path.dirname(socketPath),'Records.lvault')),{code:'ENOENT'},'Only run against an empty vault');
function connect(){
  const proc=spawn(main,['--mcp'],{stdio:['pipe','pipe','pipe']});
  const exits=once(proc,'exit');let diagnostic=0;
  proc.stderr.on('data',b=>{diagnostic+=b.length});
  const lines=createInterface({input:proc.stdout})[Symbol.asyncIterator]();
  let next=0;
  async function send(method,params,notification=false){
    const id=++next;
    proc.stdin.write(JSON.stringify({jsonrpc:'2.0',...(notification?{}:{id}),method,params})+'\n');
    if(notification)return;
    const line=(await lines.next()).value;
    assert.ok(line,'Empty reply');
    const r=JSON.parse(line);assert.equal(r.id,id);assert.equal(r.jsonrpc,'2.0');assert.ok(r.result);
    return r.result;
  }
  return {
    async init(){
      const info=await send('initialize',{protocolVersion:'2025-11-25',capabilities:{},clientInfo:{name:'Local Vault release smoke',version:'1'}});
      assert.equal(info.serverInfo.name,'local-vault');await send('notifications/initialized',{},true);
      const schema=await send('tools/list',{});
      assert.deepEqual(schema.tools.map(t=>t.name),['start_login','login_status','session_view','session_action','end_session']);
    },
    async call(name,args){
      const r=await send('tools/call',{name,arguments:args});
      const data=JSON.parse(r.content[0].text);
      assert.ok(!('password'in data||'username'in data||'actions'in data||'text'in data||'approval_url'in data||'secret'in data));
      return data;
    },
    async close(){proc.stdin.end();const [status]=await exits;assert.equal(status,0);assert.equal(diagnostic,0)}
  };
}
const owner=connect(),other=connect();
const timeout=setTimeout(()=>process.exit(1),35000);
try {
  await Promise.all([owner.init(),other.init()]);
  console.log('Two independent packaged clients initialised. Five tool schemas match.');
  const request={origin:'https://orchard.example',task:'Read the fictional Orchard invoice',alias:'Studio'};
  assert.equal((await owner.call('start_login',{...request,password:'fixture'})).state,'rejected');
  assert.equal((await owner.call('get_password',request)).state,'rejected');
  const opening=await owner.call('start_login',request);
  assert.equal(opening.state,'pending');assert.ok(opening.seconds_left<=120&&opening.seconds_left>0);
  const mode=await lstat(socketPath);assert.ok(mode.isSocket());assert.equal(mode.mode&0o777,0o600);
  const id={request_id:opening.request_id};
  assert.equal((await owner.call('start_login',request)).request_id,id.request_id);
  assert.equal((await owner.call('session_view',id)).state,'pending');
  assert.equal((await owner.call('session_action',{...id,action:'click',ref:'1234567812345678'})).state,'pending');
  assert.equal((await other.call('login_status',id)).state,'unavailable');
  assert.equal((await other.call('end_session',id)).state,'unavailable');
  assert.equal((await other.call('start_login',request)).state,'busy');
  console.log('Unapproved viewing and actions withheld. Foreign client denied. No approval link. Socket mode 0600.');
  assert.equal((await owner.call('end_session',id)).state,'closed');
  assert.equal((await owner.call('login_status',id)).state,'closed');
  assert.equal((await owner.call('session_view',id)).state,'closed');
  console.log('End and subsequent read verified. No owner authentication or live account involved.');
}finally{
  await Promise.all([owner.close(),other.close()]);clearTimeout(timeout)
}
