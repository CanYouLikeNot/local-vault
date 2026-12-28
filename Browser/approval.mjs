import {createHash,randomBytes,verify,createPublicKey} from 'node:crypto';
import {generateRegistrationOptions,verifyRegistrationResponse,generateAuthenticationOptions,verifyAuthenticationResponse} from '@simplewebauthn/server';

export const token=()=>randomBytes(32).toString('base64url');
export const digest=b=>createHash('sha256').update(b).digest();
const bytes=x=>Buffer.from(x,'base64url');
const pack=x=>Buffer.from(x).toString('base64url');
const assert=ok=>{if(!ok)throw Error('Request unavailable')};
function deviceProof(point,data,proof){
  try{
    const p=bytes(point),sig=bytes(proof);
    if(p.length!==65||p[0]!==4||sig.length!==64)return false;
    const publicKey=createPublicKey({format:'jwk',key:{kty:'EC',crv:'P-256',x:pack(p.subarray(1,33)),y:pack(p.subarray(33))}});
    return verify('sha256',data,{key:publicKey,dsaEncoding:'ieee-p1363'},sig);
  }catch{return false}
}
export function checkCode(key) {
  return String(digest(bytes(key)).readUInt32BE(0)%1_000_000).padStart(6,'0');
}
export class Approvals {
  constructor(site,events,clock=Date.now){
    this.site=site;this.rpID=new URL(site).hostname;this.events=events;this.clock=clock;
    this.phone=null;this.link=null;this.pair=null;this.challenge=null;this.nonces=new Map();
  }
  enrol(){
    this.clear();this.pair={token:token(),expiry:this.clock()+180000};
    return this.site+'/#pair.'+this.pair.token;
  }
  configure(phone){
    assert(phone.site===this.site&&phone.credential&&phone.publicKey&&phone.deviceKey);
    this.clear();this.phone=phone;
  }
  clear(){
    this.link=null;this.pair=null;this.challenge=null;this.nonces.clear();
  }
  start(input){
    const choices=Array.isArray(input)?input:[input];
    assert(this.phone&&choices.length>0&&choices.length<=100);
    const signed=choices[0],d=JSON.parse(bytes(signed).toString('utf8'));
    for(const value of choices){
      const other=JSON.parse(bytes(value).toString('utf8'));
      assert(other.purpose==='LocalVault.approve.v1'&&other.expires===d.expires&&other.expires*1000>this.clock()&&
        other.request.id===d.request.id&&other.request.task===d.request.task&&other.request.origin===d.request.origin);
    }
    this.clear();
    const tag=token();
    this.link={tag,signed,choices,id:d.request.id,state:'pending',expiry:d.expires*1000,attempted:false};
    return this.site+'/#request.'+tag;
  }
  url(){return this.link?this.site+'/#request.'+this.link.tag:null}
  progress(id,state,extra={}){
    if(this.link?.id!==id)return;
    if(this.link.state!==state){this.link.ownerNonce=token();this.link.state=state}
    this.link.kind=extra.kind;this.link.reason=extra.reason;
    if(['closed','denied','failed','expired'].includes(state)){this.link.expiry=this.clock()+25_000;this.link.choices=[]}
  }
  async register(body){
    const p=this.pair;assert(p && p.expiry>this.clock() && p.token===body.token);
    if(body.op==='setup'){
      assert(!p.busy);
      const opts=await generateRegistrationOptions({rpName:'Local Vault',rpID:this.rpID,userName:'iPhone approval',
        userDisplayName:'Local Vault approvals',userID:randomBytes(24),attestationType:'none',supportedAlgorithmIDs:[-7],
        authenticatorSelection:{authenticatorAttachment:'platform',residentKey:'preferred',userVerification:'required'},timeout:90000});
      p.challenge=opts.challenge;return {options:opts};
    }
    assert(body.op==='enrol'&&p.challenge&&!p.busy);
    p.busy=true;
    try{
      assert(deviceProof(body.deviceKey,Buffer.from('LocalVault.pair.v1:'+p.challenge),body.proof));
      const check=await verifyRegistrationResponse({response:body.registration,expectedChallenge:p.challenge,expectedOrigin:this.site,expectedRPID:this.rpID,requireUserVerification:true});
      assert(this.pair===p && check.verified && check.registrationInfo && p.expiry>this.clock());
      const c=check.registrationInfo.credential,code=checkCode(body.deviceKey);
      this.pair=null;
      this.events({type:'pairedCandidate',credential:c.id,publicKey:pack(c.publicKey),deviceKey:body.deviceKey,site:this.site,code});
      return {code};
    }finally{p.busy=false}
  }
  async handle(b){
    if(b.op==='setup'||b.op==='enrol')return this.register(b);
    const link=this.link;
    assert(this.phone&&link&&link.tag===b.token&&this.clock()<link.expiry);
    if(b.op==='hello'){
      const nonce=token();
      if(this.nonces.size>24)this.nonces.clear();
      this.nonces.set(nonce,this.clock()+30000);return {nonce};
    }
    const validUntil=this.nonces.get(b.hello);this.nonces.delete(b.hello);
    assert(validUntil>this.clock()&&deviceProof(this.phone.deviceKey,Buffer.from('LocalVault.access.v1:'+link.tag+':'+b.hello+':'+b.op),b.identity));
    if(b.op==='read'){
      let options=null,accounts;
      if(link.state==='pending'&&!link.attempted){
        accounts=await Promise.all(link.choices.map(async details=>({details,options:await generateAuthenticationOptions({
          rpID:this.rpID,allowCredentials:[{id:this.phone.credential}],challenge:digest(bytes(details)),userVerification:'required',timeout:80000})})));
        if(accounts.length===1){options=accounts[0].options;accounts=undefined}
      }
      return {state:link.state,details:link.signed,accounts,options,kind:link.kind,reason:link.reason,ownerNonce:link.ownerNonce};
    }
    if(b.op==='approve'){
      const choice=b.choice??0;
      assert(Number.isInteger(choice)&&choice>=0&&choice<link.choices.length);
      const signed=link.choices[choice];
      assert(link.state==='pending'&&!link.attempted&&deviceProof(this.phone.deviceKey,bytes(signed),b.signature));
      link.attempted=true;
      const check=await verifyAuthenticationResponse({response:b.assertion,expectedChallenge:pack(digest(bytes(signed))),expectedOrigin:this.site,
        expectedRPID:this.rpID,requireUserVerification:true,
        credential:{id:this.phone.credential,publicKey:new Uint8Array(bytes(this.phone.publicKey)),counter:0}});
      assert(check.verified&&b.assertion.id===this.phone.credential&&this.link===link&&this.clock()<link.expiry&&link.state==='pending');
      link.signed=signed;link.choices=[];link.state='signing_in';link.expiry=this.clock()+900000;
      this.events({type:'phoneApproved',id:link.id,signature:b.signature,choice});return {state:link.state};
    }
    if(b.op==='stop'){
      link.state='closed';link.expiry=this.clock()+25000;this.events({type:'phoneStopped',id:link.id});return {state:'closed'};
    }
    if(b.op==='code'){
      assert(link.state==='needs_owner'&&link.kind==='code'&&link.ownerNonce&&typeof b.code==='string'&&/^[0-9]{4,10}$/.test(b.code));
      assert(deviceProof(this.phone.deviceKey,Buffer.from('LocalVault.code.v1:'+link.ownerNonce+':'+b.code),b.signature));
      link.ownerNonce=null;link.state='signing_in';this.events({type:'ownerCode',id:link.id,code:b.code});return {state:'signing_in'};
    }
    if(b.op==='confirm'&&link.state==='needs_owner'&&link.kind==='confirm'){
      assert(deviceProof(this.phone.deviceKey,Buffer.from('LocalVault.confirm.v1:'+link.ownerNonce),b.signature));
      link.ownerNonce=null;link.state='signing_in';this.events({type:'ownerConfirm',id:link.id});return {state:'signing_in'};
    }
    throw Error('Unavailable');
  }
}

