import {test} from 'node:test';
import assert from 'node:assert/strict';
import {Coordinator} from '../gateway.mjs';
import {tools,validate} from '../contract.mjs';
import {randomUUID} from 'node:crypto';
const args={origin:'https://login.orchard.example',task:'Find the latest invoice',alias:'Studio'};
function setup(){
  const messages=[],peer={},other={},out=[];let n=0;
  const service=new Coordinator(m=>messages.push(m),()=>n);
  const call=(op,a,p=peer)=>service.call(p,op,a,m=>out.push(m));
  call('start_login',args);const id=messages[0].id,ref={request_id:id};
  service.receive({type:'local',id});
  return {messages,out,service,peer,other,call,id,ref,jump:x=>{n+=x;service.expire()}};
}
test('tool names and schemas reject secret arguments and lookalikes',()=>{
  assert.deepEqual(tools.map(x=>x.name),['start_login','login_status','session_view','session_action','end_session']);
  for(const arg of [{...args,approved:true},{...args,code:1},{...args,origin:'https://user@site.example/'},{...args,origin:'https://127.0.0.1'},{...args,origin:'https://localhost'},{...args,origin:'https://billing.example:8443'},{...args,task:'\n'},{...args,task:'a'.repeat(400)}])assert.equal(validate('start_login',arg),false);
  assert.equal(validate('get_password',{}),false);
});
test('one account, one task, one live connection',()=>{
  const {messages,out,service,call,peer,other,id,ref}=setup();
  assert.equal(out.at(-1).state,'pending');
  call('start_login',args);assert.equal(out.at(-1).request_id,id);
  call('start_login',{...args,task:'Different task'});assert.equal(out.at(-1).state,'busy');
  call('session_view',ref);assert.equal(out.at(-1).state,'pending');assert.equal(messages.length,1);
  service.receive({type:'running',id});service.receive({type:'progress',id,state:'ready'});
  call('login_status',ref,other);assert.equal(out.at(-1).state,'unavailable');
  call('session_view',ref);assert.equal(messages.at(-1).type,'action');
  service.receive({type:'actionResult',id,key:messages.at(-1).key,result:{state:'ready',text:'Invoice fixture'}});
  assert.equal(out.at(-1).text,'Invoice fixture');service.disconnect(other);assert.ok(service.current);
  service.disconnect(peer);assert.equal(service.current,null);assert.equal(messages.at(-1).type,'cancel');
  call('end_session',ref);assert.equal(out.at(-1).state,'closed');
});
test('polling cannot prolong pending or active requests',()=>{
  let s=setup();s.jump(119999);s.call('login_status',s.ref);s.jump(2);assert.equal(s.service.current,null);
  s=setup();s.service.receive({type:'running',id:s.id});s.jump(299999);s.call('login_status',s.ref);s.jump(2);assert.equal(s.service.current,null);
});
test('queued prompts, cancellations, stale callbacks and stop cannot reopen access',()=>{
  const s=setup();s.service.receive({type:'ended',id:s.id,state:'denied'});
  s.service.receive({type:'running',id:s.id});s.call('login_status',s.ref);assert.equal(s.out.at(-1).state,'denied');
  for(let i=0;i<5;i++){s.call('start_login',args);s.service.finish()}
  assert.equal(s.out.at(-1).state,'rate_limited');
  assert.equal(validate('session_action',{request_id:randomUUID(),ref:'0123456789abcdef',action:'runJS'}),false);
});

