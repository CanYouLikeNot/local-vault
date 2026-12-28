import {tools} from '../Browser/contract.mjs';
import {writeFileSync} from 'node:fs';
const format={
  version:1,transport:'local stdio MCP',supportedClients:['Codex'],
  ownerApproval:'One account, task, origin and live client connection. Local system verification or paired phone proof.',
  limits:{decisionSeconds:120,idleSeconds:300,maximumSeconds:900,concurrent:1},
  states:['pending','signing_in','needs_owner','ready','denied','expired','closed','busy','rate_limited','unavailable','failed','invalid','rejected'],
  futureFolio:{enabled:false,allowedMethodsAfterSeparateAuthorisation:['start_login','login_status','end_session'],persistedFields:[]},
  tools
};
writeFileSync(new URL('./contract-v1.json',import.meta.url),JSON.stringify(format,null,2)+'\n');
