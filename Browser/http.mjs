import http from 'node:http';
import {readFileSync} from 'node:fs';
import {execFileSync,spawn} from 'node:child_process';
import {Approvals} from './approval.mjs';

const files=new Map([
  ['/', ['text/html; charset=utf-8',readFileSync(new URL('./phone/index.html',import.meta.url))]],
  ['/screen.css',['text/css; charset=utf-8',readFileSync(new URL('./phone/screen.css',import.meta.url))]],
  ['/approve.js',['text/javascript; charset=utf-8',readFileSync(new URL('./phone/approve.js',import.meta.url))]],
  ['/webauthn.js',['text/javascript; charset=utf-8',readFileSync(new URL('./node_modules/@simplewebauthn/browser/dist/bundle/index.umd.min.js',import.meta.url))]]
]);
export function portalServer(approvals) {
  const {host,origin}=new URL(approvals.site);
  let period=Date.now(),count=0;
  const srv=http.createServer({maxHeaderSize:8192,headersTimeout:7000,requestTimeout:10000},async(req,res)=>{
    res.setHeader('Cache-Control','no-store');
    res.setHeader('Content-Security-Policy',"default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; frame-ancestors 'none'; form-action 'none'; base-uri 'none'; object-src 'none'");
    res.setHeader('X-Frame-Options','DENY');
    res.setHeader('X-Content-Type-Options','nosniff');
    res.setHeader('Referrer-Policy','no-referrer');
    res.setHeader('Permissions-Policy','camera=(), microphone=(), geolocation=(), publickey-credentials-get=(self), publickey-credentials-create=(self)');
    try{
      if(req.headers.host!==host||!['127.0.0.1','::ffff:127.0.0.1'].includes(req.socket.remoteAddress))throw Error();
      if(Date.now()-period>60000){period=Date.now();count=0}
      if(++count>250)throw Error();
      if(req.method==='GET'&&files.has(req.url)){
        const [type,data]=files.get(req.url);res.setHeader('Content-Type',type);res.end(data);return;
      }
      if(req.method!=='POST'||req.url!=='/api'||req.headers.origin!==origin||req.headers['content-type']!=='application/json'||
        (req.headers['sec-fetch-site'] && req.headers['sec-fetch-site']!=='same-origin'))throw Error();
      const buffers=[];let n=0;
      for await(const chunk of req){n+=chunk.length;if(n>32768)throw Error();buffers.push(chunk)}
      const reply=await approvals.handle(JSON.parse(Buffer.concat(buffers).toString('utf8')));
      res.setHeader('Content-Type','application/json');res.end(JSON.stringify(reply));
    }catch{res.writeHead(403,{'Content-Type':'application/json'});res.end('{"state":"unavailable"}')}
  });
  srv.maxConnections=15;srv.on('clientError',(_,socket)=>socket.destroy());
  return srv;
}
// The CLI shim on macOS can orphan a foreground process. Signal the actual executable.
const ts='/Applications/Tailscale.app/Contents/MacOS/tailscale',port=9843;
// macOS uses one binary for the GUI and CLI. The app runs with no shell or terminal.
// Request CLI mode only for Tailscale children. Keep the rest of the app environment unchanged.
const cliEnv=()=>({...process.env,TAILSCALE_BE_CLI:'1'});
const inspect=(args)=>JSON.parse(execFileSync(ts,args,{env:cliEnv(),timeout:5000,stdio:['ignore','pipe','ignore'],maxBuffer:2048*1024,encoding:'utf8'}));
export async function privatePortal(onEvent) {
  const status=inspect(['status','--json']),name=status.Self?.DNSName?.replace(/\.$/,'').toLowerCase();
  if(status.BackendState!=='Running'||!/^[a-z0-9-]+\.[a-z0-9.-]+\.ts\.net$/.test(name))throw Error();
  const current=inspect(['serve','status','--json']);
  const branches=config=>[config,...Object.values(config.Foreground||{})];
  if(branches(current).some(c=>c.TCP?.[port]||c.Web?.[name+':'+port]||c.AllowFunnel?.[name+':'+port]))throw Error();
  const approvals=new Approvals('https://'+name+':'+port,onEvent);
  const server=portalServer(approvals);
  await new Promise((resolve,reject)=>{server.on('error',reject);server.listen(0,'127.0.0.1',resolve)});
  let proc,closed=false;
  function stop(){
    if(closed)return;
    closed=true;approvals.clear();approvals.phone=null;server.close();server.closeAllConnections();
    if(proc?.exitCode===null)proc.kill('SIGTERM');
  }
  try{
    const url='http://127.0.0.1:'+server.address().port;
    proc=spawn(ts,['serve','--https='+port,url],{env:cliEnv(),stdio:'ignore'});
    proc.on('error',()=>stop());proc.on('exit',()=>{if(!closed){stop();onEvent({type:'portalLost'})}});
    for(let t=0;t<18;t++){
      await new Promise(resolve=>setTimeout(resolve,250));
      if(closed)break;
      const conf=inspect(['serve','status','--json']);
      const candidate=branches(conf).find(c=>c.Web?.[name+':'+port]?.Handlers?.['/']?.Proxy===url);
      if(candidate?.TCP?.[port]?.HTTPS===true&&!branches(conf).some(c=>c.AllowFunnel?.[name+':'+port]))return {approvals,stop};
    }
    throw Error();
  }catch{stop();throw Error('Private portal unavailable')}
}

