// A built-in tutorial on a reserved .example origin. No real accounts or external resources.
export const practiceOrigin='https://demo.localvault.example';
const markup=content=>'<!doctype html><html lang="en-GB"><meta charset="UTF-8"><title>Local Vault · Practice</title>'+
  '<style>body{font:16px/1.5 -apple-system,system-ui,sans-serif;color:#262825;max-width:660px;margin:90px auto;padding:0 24px}small{color:#237c70}h1{letter-spacing:-1px;font-size:32px}label,input{display:block}input,button{font:inherit;border-radius:7px;border:1px solid #e8e9e5;padding:9px 14px;margin:10px 0}a{color:#237c70}button{background:#26766b;color:#fff}</style>'+
  '<small>Local Vault / Offline practice</small>'+content+'</html>';
export function practiceSite(login) {
  if(login.url!==practiceOrigin+'/sign-in'||login.username!=='practice@example.test'||!login.password)throw Error();
  let state='start',expected=login.password;
  return async route=>{
    const req=route.request(),url=new URL(req.url());
    const show=content=>route.fulfill({status:200,contentType:'text/html; charset=utf-8',headers:{
      'Cache-Control':'no-store','Content-Security-Policy':"default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'"
    },body:markup(content)});
    if(url.origin!==practiceOrigin||url.search||url.hash||!req.isNavigationRequest())return route.abort();
    if(state==='start'&&url.pathname==='/sign-in'&&req.method()==='GET'){
      state='pending';
      return show('<h1>Orchard Books</h1><p>Fictional practice account</p><form method="post" action="/workspace"><label>Username<input name="username" autocomplete="username"></label><label>Password<input type="password" name="password" autocomplete="current-password"></label><button type="submit">Sign in</button></form>');
    }
    if(state==='pending'&&url.pathname==='/workspace'&&req.method()==='POST'){
      const body=new URLSearchParams(req.postData()||'');
      state='closed';
      const ok=body.get('username')==='practice@example.test'&&body.get('password')===expected;
      expected=null;
      if(!ok)return route.abort();
      state='open';
      return show('<h1>Orchard Books</h1><p>Local practice account. No real supplier is connected.</p><a href="/invoice">View latest invoice</a><form method="post" action="/finish"><button>Sign out</button></form>');
    }
    if(state==='open'&&url.pathname==='/invoice'&&req.method()==='GET'){
      return show('<h1>Sample invoice</h1><p>Orchard Books · Studio</p><p>Illustrated stationery</p><p>Invoice total £39.40</p><form method="post" action="/finish"><button>Sign out</button></form>');
    }
    if(state==='open'&&url.pathname==='/finish'&&req.method()==='POST'){
      state='closed';return show('<h1>Signed out</h1>');
    }
    return route.abort();
  };
}
