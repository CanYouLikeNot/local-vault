// Inert preview for a possible future Folio integration. There is no network, vault client,
// filesystem write, credential type, browser handle or approval method in this module.
const states=['pending','denied','closed','expired','ready','needs_owner','signing_in','failed','unavailable'];
const allowedKeys=(o,fields)=>o&&typeof o==='object'&&!Array.isArray(o)&&Object.keys(o).every(k=>fields.includes(k));
export function previewClient(version=1){
  if(version!==1)throw Error('Unsupported contract');
  let active=false,step=0;
  function result(state){return Object.freeze({version:1,state,example:true})}
  return Object.freeze({
    request(input){
      if(!allowedKeys(input,['origin','task','alias'])||input.origin!=='https://demo.localvault.example'||
        typeof input.task!=='string'||!input.task.trim()||input.task.length>320||
        (input.alias!==undefined&&input.alias!=='Practice'))return result('unavailable');
      if(active)return result('busy');
      active=true;step=0;return result('pending');
    },
    status(){
      if(!active)return result('closed');
      const sequence=['pending','signing_in','ready'];
      return result(sequence[Math.min(sequence.length-1,step++)]);
    },
    stop(){active=false;return result('closed')},
    // Only state is ever projected into a page. No arbitrary result data or link persists.
    display(value){return result(allowedKeys(value,['state','version','example'])&&value?.version===1&&states.includes(value.state)?value.state:'unavailable')}
  });
}
