import net from 'node:net';
import fs from 'node:fs';
import readline from 'node:readline';
import {rpc,response,validate,socketPath} from './contract.mjs';
import {fileURLToPath} from 'node:url';
import {spawn} from 'node:child_process';

const write=message=>process.stdout.write(JSON.stringify(message)+'\n');
const fail=(id,code=-32602,message='Invalid request')=>write({id,jsonrpc:'2.0',error:{code,message}});
let socket,client,initialised=false,ready=false,finished=false,expecting=null;
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));
async function connect(){
  if(socket&&!socket.destroyed)return socket;
  // Only an installed copy may open the owner UI. No credentials are ever passed here.
  const installed=fileURLToPath(new URL('../../../',import.meta.url));
  const launch=()=>{
    if(!installed.endsWith('/Local Vault.app/'))return;
    const proc=spawn('/usr/bin/open',['-g',installed],{stdio:'ignore',env:{PATH:'/usr/bin:/bin'}});proc.on('error',()=>{});proc.unref();
  };
  for(let i=0;i<28;i++){
    try{
      const s=fs.lstatSync(socketPath);
      if(!s.isSocket()||s.uid!==process.getuid()||(s.mode&0o077)!==0)throw Error();
      const peer=await new Promise((ok,no)=>{
        const c=net.createConnection(socketPath);c.once('error',no);c.once('connect',()=>ok(c));c.setTimeout(2500,()=>c.destroy());
      });
      peer.setTimeout(0);peer.on('error',()=>{});socket=peer;
      client=readline.createInterface({input:peer,crlfDelay:Infinity});
      client.on('line',line=>{try{const v=JSON.parse(line);if(expecting?.seq===v.seq){const prev=expecting;expecting=null;prev.resolve(v.value)}}catch{peer.destroy()}});
      peer.on('close',()=>{if(socket===peer){socket=null;expecting?.reject();expecting=null}});
      return peer;
    }catch{if(i===0)launch();await delay(125)}
  }
  throw Error();
}
let seq=0;
async function call(name,args){
  if(!validate(name,args))return response({state:'rejected',reason:'Check the tool fields. No secrets are accepted.'},true);
  try{
    const c=await connect();
    const value=await new Promise((resolve,reject)=>{
      const timer=setTimeout(()=>{c.destroy();reject()},18000);
      expecting={seq:++seq,resolve:v=>{clearTimeout(timer);resolve(v)},reject:()=>{clearTimeout(timer);reject()}};
      c.write(JSON.stringify({name,args,seq})+'\n');
    });
    return response(value,['invalid','failed','unavailable'].includes(value?.state));
  }catch{return response({state:'unavailable',reason:'Open Local Vault on the Mac. No credentials were supplied.'},true)}
}
async function request(line) {
  let v;try{v=JSON.parse(line)}catch{return fail(null,-32700,'Parse error')}
  if(!v||v.jsonrpc!=='2.0'||typeof v.method!=='string'||Array.isArray(v))return fail(null,-32600);
  const id=v.id;
  if(id===undefined){if(v.method==='notifications/initialized'&&initialised)ready=true;return;}
  if(!(Number.isSafeInteger(id)||typeof id==='string'&&id.length<=128))return fail(null);
  if(v.method==='initialize'){if(initialised)return fail(id);initialised=true}
  else if(!ready&&v.method!=='ping')return fail(id,-32002,'Initialisation required');
  const result=v.method==='tools/call'?await call(v.params?.name,v.params?.arguments):rpc(v.method,v.params,id,initialised);
  if(result===null)return fail(id,-32601,'Unknown method');
  write({jsonrpc:'2.0',id,result});
}
function finish(){if(finished)return;finished=true;socket?.destroy();process.exit(0)}
process.on('SIGTERM',finish);process.on('SIGINT',finish);process.stdout.on('error',finish);
process.on('uncaughtException',finish);process.on('unhandledRejection',finish);
const input=readline.createInterface({input:process.stdin,crlfDelay:Infinity});
for await(const line of input){if(line.length>16_384){fail(null);continue}await request(line)}
finish();

