import readline from 'node:readline';
import {Coordinator,listenIPC} from './gateway.mjs';
process.umask(0o077);
const emit=x=>process.stdout.write(JSON.stringify(x)+'\n');
const c=new Coordinator(emit);
let server,stopping=false;
function exit(){
  if(stopping)return;
  stopping=true;c.disable();if(server)server.close();setTimeout(()=>process.exit(0),100).unref();
  process.stdin.pause();
}
for(const event of ['SIGTERM','SIGINT','uncaughtException','unhandledRejection'])process.on(event,exit);
process.stdout.on('error',exit);
server=listenIPC(c);server.once('listening',()=>emit({type:'listening'}));
setInterval(()=>c.expire(),400).unref();
const input=readline.createInterface({input:process.stdin,crlfDelay:Infinity});
input.on('close',exit);
input.on('line',line=>{if(stopping)return;try{c.receive(JSON.parse(line))}catch{c.finish('failed')}});

