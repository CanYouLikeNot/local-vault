import {LoginSession} from './session.mjs';
import readline from 'node:readline';
process.umask(0o077);
let quitting=false,started=false;
const emit=v=>{if(!quitting)process.stdout.write(JSON.stringify(v)+'\n')};
const session=new LoginSession(emit);
async function stop(failed=false){
  if(quitting)return;
  if(failed)emit({type:'failed'});
  quitting=true;
  // Access stops before any await. Leave Chrome time to close its disposable
  // profile on a busy Mac. This does not extend a grant or accept more work.
  const deadline=setTimeout(()=>process.exit(1),36000);
  await session.close();clearTimeout(deadline);process.exit(0);
}
for(const ev of ['SIGTERM','SIGINT'])process.on(ev,()=>stop());
for(const ev of ['uncaughtException','unhandledRejection'])process.on(ev,()=>stop(true));
process.stdout.on('error',()=>stop());
const input=readline.createInterface({input:process.stdin,crlfDelay:Infinity});
input.on('close',()=>stop());
let chain=Promise.resolve();
input.on('line',line=>{
  if(quitting||line.length>600000)return stop(true);
  if(line==='{"type":"stop"}')return stop();
  chain=chain.then(async()=>{
    if(quitting)return;
    const v=JSON.parse(line);
    if(v.type==='login'&&!started){
      started=true;await session.open(v.login,v.origin,!!v.away);
    }else if(v.type==='code'){await session.supply(v.code)}
    else if(v.type==='confirm'&&session.state==='needs_owner'){await session.check()}
    else if(v.type==='action'&&session.state==='ready'){
      try{
        const result=v.op==='session_view'?await session.view():await session.action(v);
        emit({type:'actionResult',key:v.key,result});
      }catch{emit({type:'actionResult',key:v.key,result:{state:'unavailable'}})}
    }else throw Error();
  }).catch(()=>stop(true));
});
setTimeout(()=>stop(),15*60000).unref();

