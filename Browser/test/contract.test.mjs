import {test} from 'node:test';
import {readFileSync} from 'node:fs';
import assert from 'node:assert/strict';
import {previewClient} from '../../Integration/preview.mjs';
import {tools} from '../contract.mjs';
test('versioned contract matches the live tool descriptions',()=>{
  const c=JSON.parse(readFileSync(new URL('../../Integration/contract-v1.json',import.meta.url)));
  assert.deepEqual(c.tools,tools);
  assert.equal(c.version,1);
  assert.equal(c.futureFolio.enabled,false);
  assert.deepEqual(c.futureFolio.persistedFields,[]);
  assert.ok(!c.futureFolio.allowedMethodsAfterSeparateAuthorisation.includes('session_view'));
});
test('inert Folio preview rejects unsupported versions, credentials and unexpected result fields',()=>{
  assert.throws(()=>previewClient(2));
  const ui=previewClient(),other=previewClient();
  const r={origin:'https://demo.localvault.example',task:'Read the practice invoice'};
  assert.equal(ui.request({...r,password:'test-only'}).state,'unavailable');
  assert.equal(ui.request(r).state,'pending');
  assert.equal(ui.request(r).state,'busy');assert.equal(other.status().state,'closed');
  ui.status();ui.status();assert.equal(ui.status().state,'ready');
  assert.equal(ui.display({state:'ready',version:1,secret:'test-only'}).state,'unavailable');
  assert.equal(ui.stop().state,'closed');assert.equal(ui.status().state,'closed');
});
