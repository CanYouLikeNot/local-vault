import http from 'node:http';
export const origin='https://phone.vault.example';
export async function fixture(context,port){
  await context.route('**/*',async route=>{
    const q=route.request(),url=new URL(q.url());
    if(url.origin!==origin)return route.abort();
    const local=await new Promise((resolve,reject)=>{
      const request=http.request({host:'127.0.0.1',port,path:url.pathname,method:q.method(),
        headers:{'Content-Type':'application/json',Host:new URL(origin).host,Origin:origin}},r=>{
        const data=[];r.on('data',b=>data.push(b));r.on('end',()=>{
          const headers={...r.headers};delete headers['transfer-encoding'];delete headers.connection;
          resolve({status:r.statusCode,headers,body:Buffer.concat(data)});
        });
      });
      request.on('error',reject);request.end(q.postData()||undefined);
    });
    if(local.status!==200&&local.status!==403)throw Error('Unexpected private fixture response');
    await route.fulfill(local);
  });
}
