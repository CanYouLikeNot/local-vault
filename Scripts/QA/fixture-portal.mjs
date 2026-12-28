// The dedicated QA service injects loopback transport in place of Tailscale Serve.
import {writeFileSync} from 'node:fs';
import {Approvals} from './approval.mjs';
import {portalServer} from './http.mjs';
export async function fixturePortal(emit) {
  const approvals = new Approvals('https://phone.vault.example',emit);
  const server = portalServer(approvals);
  await new Promise((resolve,reject)=>{
    server.once('error',reject);
    server.listen(0,'127.0.0.1',resolve);
  });
  writeFileSync(new URL('../../../../qa.port',import.meta.url),String(server.address().port),{mode:0o600,flag:'wx'});
  return {approvals,stop(){
    approvals.clear();approvals.phone=null;
    server.close();server.closeAllConnections();
  }};
}
