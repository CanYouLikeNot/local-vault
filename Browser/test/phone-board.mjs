// Place unedited synthetic screenshots side by side in a local review document.
import {chromium} from 'playwright-core';
import {readFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import path from 'node:path';
const root=fileURLToPath(new URL('../../artifacts',import.meta.url));
const names=['phone-approve','phone-code','phone-ready'];
const source=n=>'data:image/png;base64,'+readFileSync(path.join(root,n+'.png')).toString('base64');
const browser=await chromium.launch({channel:'chrome',headless:true,chromiumSandbox:true});
try{
  const context=await browser.newContext({viewport:{width:1289,height:908},offline:true});
  const page=await context.newPage();
  await page.setContent('<!doctype html><meta charset="utf-8"><style>body{margin:0;padding:27px 0;display:flex;gap:26px;justify-content:center;background:#f4f4f1}img{border:1px solid #e2e3df;border-radius:13px}</style>'+names.map(n=>'<img width="393" height="852" alt="Test screen" src="'+source(n)+'">').join(''));
  await page.evaluate(()=>Promise.all(Array.from(document.images,x=>x.decode())));
  await page.screenshot({path:path.join(root,'phone-journey-folio.png'),fullPage:true});
  // A two-screen walkthrough at natural phone scale for the private guide.
  await page.setViewportSize({width:840,height:890});
  await page.setContent('<!doctype html><meta charset="utf-8"><style>body{margin:0;padding:18px 0;display:flex;gap:18px;justify-content:center;background:#f4f4f1}img{border:1px solid #e2e3df;border-radius:13px}</style>'+
    ['phone-before-choice','phone-choose'].map(n=>'<img width="393" height="852" alt="Test screen" src="'+source(n)+'">').join(''));
  await page.evaluate(()=>Promise.all(Array.from(document.images,x=>x.decode())));
  await page.screenshot({path:path.join(root,'phone-review-guide.png'),fullPage:true});
}finally{await browser.close()}
