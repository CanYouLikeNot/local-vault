import {randomUUID} from 'node:crypto';
import fs from 'node:fs';
import net from 'node:net';
import path from 'node:path';
import readline from 'node:readline';
import {performance} from 'node:perf_hooks';
import {socketPath,validate} from './contract.mjs';
import {privatePortal} from './http.mjs';

export class Coordinator {
  constructor(emit,clock=()=>performance.now(),makePortal=privatePortal){
    this.emit=emit;this.clock=clock;this.makePortal=makePortal;
    this.current=null;this.portal=null;this.generation=0;this.starts=[];this.closed=new WeakMap();
  }
  async startPortal(message){
    this.disable();
    const current=this.generation;
    try{
      const portal=await this.makePortal(evt=>{if(current===this.generation)this.fromPhone(evt)});
      if(current!==this.generation){portal.stop();return}
      this.portal=portal;
      if(message.type==='pair'){
        this.emit({type:'pairURL',url:this.portal.approvals.enrol()});
      }else{
        this.portal.approvals.configure(message.phone);
        this.emit({type:'online'});
      }
    }catch{if(current===this.generation){this.disable();this.emit({type:'portalLost'})}}
  }
  disable(){
    this.generation++;this.finish('closed');this.portal?.stop();this.portal=null;
  }
  fromPhone(ev){
    if(ev.type==='portalLost'){this.disable();this.emit(ev);return}
    if(ev.type==='pairedCandidate'){this.emit(ev);return}
    const request=this.current;
    if(!request||ev.id!==request.id)return;
    if(ev.type==='phoneStopped')return this.finish('closed');
    if(ev.type==='phoneApproved'){
      if(request.state!=='pending'||!request.link)return;
      request.state='signing_in';
    }
    if(ev.type==='ownerCode'||ev.type==='ownerConfirm'){
      if(request.state!=='needs_owner'||!request.link||!request.approved)return;
    }
    this.emit(ev);
  }
  status(){
    const r=this.current;
    if(!r)return {state:'unavailable'};
    const s={request_id:r.id,state:r.state,seconds_left:Math.max(0,Math.ceil((r.deadline-this.clock())/1000))};
    if(r.link)s.approval_url=r.link;
    if(r.state==='pending')s.next=r.link?'Show the owner the private approval link. Poll this request.':'Wait for the decision in the Mac app.';
    if(r.state==='needs_owner'){
      s.method=r.kind;s.next=r.link?'Complete the owner step on the private approval page. Never ask for codes in chat.':'Complete the owner step on the Mac.';
    }
    if(r.handover)s.follow_up='Check the provider’s official help and suggest a verified alternative for next time. Do not change security settings.';
    if(r.state==='ready')s.next='Use session_view for this task. Close with end_session.';
    return s;
  }
  ack(){
    const r=this.current;
    if(!r?.initial)return;
    r.initial(this.status());r.initial=null;
  }
  expire(){
    const r=this.current;
    if(!r)return;
    if(this.clock()>=r.deadline||this.clock()>=r.idle)return this.finish('expired');
    if(r.initial&&this.clock()>=r.started+3000)this.ack();
  }
  finish(status='closed'){
    const r=this.current;
    if(!r)return;
    this.current=null;
    this.portal?.approvals.progress(r.id,status);
    const value={state:status,request_id:r.id};
    this.closed.set(r.peer,value);r.initial?.(value);r.pending?.reply(value);
    this.emit({type:'cancel',id:r.id});
  }
  receive(m){
    if(m.type==='pair'||m.type==='arm'){void this.startPortal(m);return}
    if(m.type==='disarm'){this.disable();return}
    if(m.type==='paired'&&this.portal){
      try{this.portal.approvals.configure(m.phone);this.emit({type:'online'})}
      catch{this.disable();this.emit({type:'portalLost'})}
      return;
    }
    this.expire();
    const r=this.current;if(!r||r.id!==m.id)return;
    if(m.type==='challenge'&&this.portal&&r.state==='pending'&&!r.link){
      try{
        if(!Array.isArray(m.choices)||m.choices.length>100||!m.choices.length)throw Error();
        for(const signed of m.choices){
          const raw=JSON.parse(Buffer.from(signed,'base64url').toString('utf8'));
          if(raw.request.id!==r.id||raw.request.origin!==r.origin||raw.request.task!==r.task||raw.request.alias!==r.alias)throw Error();
        }
        r.link=this.portal.approvals.start(m.choices);this.ack();
      }catch{this.finish('failed')}
      return;
    }
    if(m.type==='local'){this.ack();return}
    if(m.type==='ended'){this.finish(['denied','failed','expired','closed'].includes(m.state)?m.state:'closed');return}
    if(m.type==='running'&&!r.approved){
      r.approved=true;r.state='signing_in';r.deadline=this.clock()+900000;r.idle=this.clock()+300000;
      this.portal?.approvals.progress(r.id,r.state);this.ack();return;
    }
    if(!r.approved)return;
    if(m.type==='progress'&&['signing_in','needs_owner','ready'].includes(m.state)){
      r.state=m.state;r.kind=['code','confirm','manual'].includes(m.kind)?m.kind:'manual';
      if(m.state==='needs_owner')r.handover=true;
      r.idle=this.clock()+300000;this.portal?.approvals.progress(r.id,m.state,{kind:r.kind});
    }
    if(m.type==='actionResult'&&r.pending?.key===m.key){
      const p=r.pending;r.pending=null;
      if(r.state!=='ready')return p.reply(this.status());
      p.reply(m.result||{state:'unavailable'});
    }
  }
  call(peer,name,args,reply){
    this.expire();
    if(!validate(name,args))return reply({state:'invalid'});
    const r=this.current;
    if(name==='start_login'){
      if(r){
        if(r.peer===peer&&r.origin===args.origin&&r.alias===(args.alias||'')&&r.task===args.task)return reply(this.status());
        return reply({state:'busy'});
      }
      const t=this.clock();this.starts=this.starts.filter(s=>s>t-60000);
      if(this.starts.length>=5)return reply({state:'rate_limited'});
      this.starts.push(t);
      const req={id:randomUUID(),origin:args.origin,task:args.task,alias:args.alias||''};
      this.current={...req,peer,state:'pending',started:t,deadline:t+120000,idle:Infinity,initial:reply};
      this.emit({type:'request',...req});return;
    }
    if(!r||r.id!==args.request_id||r.peer!==peer){
      const prev=this.closed.get(peer);return reply(prev?.request_id===args.request_id?prev:{state:'unavailable'});
    }
    if(name==='login_status')return reply(this.status());
    if(name==='end_session'){this.finish();return reply({state:'closed',request_id:r.id})}
    if(!r.approved||r.state!=='ready'||r.pending)return reply(this.status());
    r.idle=this.clock()+300000;
    const key=randomUUID();r.pending={key,reply};
    this.emit({type:'action',id:r.id,key,op:name,...(name==='session_action'?{ref:args.ref,action:args.action,text:args.text}: {})});
  }
  disconnect(peer){if(this.current?.peer===peer)this.finish()}
}

export function listenIPC(coord,socket=socketPath){
  const dir=path.dirname(socket);const attr=fs.lstatSync(dir);
  if(!attr.isDirectory()||attr.uid!==process.getuid()||(attr.mode&0o077))throw Error();
  if(fs.existsSync(socket)){
    const s=fs.lstatSync(socket);if(!s.isSocket()||s.uid!==process.getuid())throw Error();
    fs.unlinkSync(socket);
  }
  const server=net.createServer(c=>{
    let line='',waiting=false;
    c.setEncoding('utf8');c.on('error',()=>{});c.on('close',()=>coord.disconnect(c));
    c.on('data',chunk=>{
      line+=chunk;
      if(line.length>8192)return c.destroy();
      let end;
      while((end=line.indexOf('\n'))>=0){
        let m;try{m=JSON.parse(line.slice(0,end))}catch{return c.destroy()}
        line=line.slice(end+1);if(waiting||!Number.isSafeInteger(m?.seq))return c.destroy();
        waiting=true;
        coord.call(c,m.name,m.args,value=>{waiting=false;if(!c.destroyed)c.write(JSON.stringify({seq:m.seq,value})+'\n')});
      }
    });
  });
  server.maxConnections=24;server.listen(socket,()=>fs.chmodSync(socket,0o600));return server;
}

