import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import {JsonStore} from '../src/infra/json-store.js';
import {SQLiteStore} from '../src/infra/sqlite-store.js';
import {BotService} from '../src/services/bot-service.js';
import {ReviewService} from '../src/services/review-service.js';
import {LeadDeletionService} from '../src/services/lead-deletion-service.js';
import {TeamAccessService} from '../src/services/team-access-service.js';
import {createHandler} from '../src/app.js';

function fixture(t,Store=JsonStore){
  const directory=fs.mkdtempSync(path.join(os.tmpdir(),'lead-deletion-'));const store=new Store(directory);store.load();const extras=[];
  t.after(()=>{for(const db of extras)db.close?.();store.close?.();fs.rmSync(directory,{recursive:true,force:true});});
  const service=new BotService({store,evolution:{configured:()=>false},dispatchEnabled:false});
  const items=Array.from({length:120},(_,i)=>({schemaVersion:1,dataMode:'live',sourceId:`synthetic-${i}`,sourceFile:'Mesmo nome.pdf',sourceBatchId:i<110?'batch-a':'batch-b',name:`Pessoa ${i}`,phones:[`1199999${1000+i}`],infractionCode:i%2?'703-01':'527-41',infractionDescription:'Descrição sintética'}));
  service.importLeads(items);service.setLeadPermission(store.state.leads.map(item=>item.id),'approved','Fixture sem rede');
  store.update(state=>{state.campaigns.push({id:'campaign',status:'paused'});state.jobs.push(...state.leads.slice(0,4).map((lead,i)=>({id:`job${i}`,campaignId:'campaign',leadId:lead.id,phone:lead.phones[0],message:`Histórico ${i}`,leadSnapshot:{name:lead.name},status:i===0?'sent':i===1?'failed':'queued',attempts:i<2?1:0})));state.attendance={settings:{autoReplyEnabled:false},conversations:[{id:'conversation',phone:state.leads[0].phones[0],messages:[{id:'message',text:'Histórico preservado'}]}]};state.suppressedPhones.push('5511888888888');});
  let now=Date.parse('2026-12-09T12:00:00Z');const review=new ReviewService({store}),deletion=new LeadDeletionService({store,review,clock:()=>new Date(now)}),actor={actorId:'admin'};
  const input=extra=>({scope:'selection',ids:store.state.leads.slice(0,4).map(item=>item.id),sourceKey:'all',infractionCode:'',importRevision:review.index().importRevision,...extra});
  return {store,service,review,deletion,actor,input,items,extras,advance:ms=>now+=ms};
}

for(const Store of [JsonStore,SQLiteStore])test(`${Store.name}: contact deletion preserves history, cancels only queued messages and prevents automatic reimport after restart`,t=>{
  const c=fixture(t,Store),before=structuredClone(c.store.state),plan=c.deletion.preview(c.input(),c.actor);assert.equal(plan.contacts,4);assert.equal(plan.pendingToCancel,2);assert.equal(plan.historicalPreserved,2);assert.deepEqual(c.store.state,before);
  const result=c.deletion.confirm({planId:plan.planId,confirmed:true},c.actor);assert.equal(result.deleted,4);assert.equal(c.store.state.leads.length,116);
  assert.deepEqual(c.store.state.jobs.slice(0,2),before.jobs.slice(0,2));assert.ok(c.store.state.jobs.slice(2).every(job=>job.status==='cancelled'));assert.deepEqual(c.store.state.attendance,before.attendance);assert.deepEqual(c.store.state.suppressedPhones,before.suppressedPhones);
  assert.ok(c.store.state.leadDeletionTombstones.every(item=>/^[a-f0-9]{64}$/.test(item.id)&&!JSON.stringify(item).includes('Pessoa')));
  assert.throws(()=>c.deletion.confirm({planId:plan.planId,confirmed:true},c.actor),error=>error.status===410);
  c.store.close?.();const loaded=new Store(c.store.dataDir);loaded.load();c.extras.push(loaded);const restarted=new BotService({store:loaded,evolution:{configured:()=>false}});
  const imported=restarted.importLeads(c.items);assert.equal(imported.ignored,4);assert.equal(imported.inserted,0);assert.equal(loaded.state.leads.length,116);
});

test('file deletion targets every code and page of one exact batch/file pair',t=>{
  const c=fixture(t),sourceKey=JSON.stringify(['batch-a','Mesmo nome.pdf']),plan=c.deletion.preview(c.input({scope:'file',sourceKey,infractionCode:'703-01',ids:undefined}),c.actor);
  assert.equal(plan.contacts,110);assert.equal(plan.sourceFile,'Mesmo nome.pdf');
  c.deletion.confirm({planId:plan.planId,confirmed:true},c.actor);assert.equal(c.store.state.leads.length,10);assert.ok(c.store.state.leads.every(lead=>lead.sourceBatchId==='batch-b'));
  assert.equal(c.review.index().facets.sources.length,1);
});

test('contact deletion blocks invalid scope, stale or foreign selection, active sends and ambiguous outcomes',async t=>{
  for(const scenario of ['all-files','duplicates','foreign','scope','stale','active','sending','unknown','unconfirmed','actor','expired','changed-queue','changed-lead'])await t.test(scenario,t=>{
    const c=fixture(t);let input=c.input();
    if(scenario==='all-files')input={...input,scope:'file',sourceKey:'all'};
    if(scenario==='duplicates')input.ids.push(input.ids[0]);
    if(scenario==='foreign')input.sourceKey=JSON.stringify(['batch-b','Mesmo nome.pdf']);
    if(scenario==='scope')input.scope='everything';
    if(scenario==='stale')input.importRevision='review:stale';
    if(scenario==='active')c.store.state.campaigns[0].status='active';
    if(['sending','unknown'].includes(scenario))c.store.state.jobs[0].status=scenario;
    if(['all-files','duplicates','foreign','scope','stale','active','sending','unknown'].includes(scenario)){const before=structuredClone(c.store.state);assert.throws(()=>c.deletion.preview(input,c.actor));assert.deepEqual(c.store.state,before);return;}
    const plan=c.deletion.preview(input,c.actor);let body={planId:plan.planId,confirmed:true},actor=c.actor;
    if(scenario==='unconfirmed')body.confirmed=false;
    if(scenario==='actor')actor={actorId:'other'};
    if(scenario==='expired')c.advance(300001);
    if(scenario==='changed-queue')c.store.state.jobs[2].status='sent';
    if(scenario==='changed-lead')c.store.state.leads[0].name='Nome alterado';
    const before=structuredClone(c.store.state);assert.throws(()=>c.deletion.confirm(body,actor));assert.deepEqual(c.store.state,before);
  });
});

test('SQLite contact deletion rolls back contacts, tombstones and cancellations together on disk failure',t=>{
  const c=fixture(t,SQLiteStore),before=structuredClone(c.store.state),plan=c.deletion.preview(c.input(),c.actor);
  c.store.db.exec("CREATE TRIGGER reject_deletion BEFORE INSERT ON records WHEN NEW.collection='leadDeletionTombstones' BEGIN SELECT RAISE(ABORT,'synthetic failure'); END;");
  assert.throws(()=>c.deletion.confirm({planId:plan.planId,confirmed:true},c.actor),/synthetic failure/);assert.deepEqual(c.store.state,before);
  const loaded=new SQLiteStore(c.store.dataDir);loaded.load();c.extras.push(loaded);assert.deepEqual(loaded.state,before);
});

test('contact deletion HTTP requires an administrator, valid preview and same-origin cookie confirmation',async t=>{
  const c=fixture(t),team=new TeamAccessService({store:c.store});for(const role of ['admin','operator'])await team.createUser({username:`fixture.${role}`,role,name:role,password:'synthetic-password-2026'},{role:'root'});
  const server=http.createServer(createHandler({service:c.service,review:c.review,leadDeletion:c.deletion,team,config:{adminToken:'synthetic-root'}}));await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));t.after(()=>server.close());const base=`http://127.0.0.1:${server.address().port}`;
  const request=(url,body,headers={})=>fetch(base+url,{method:'POST',headers:{'content-type':'application/json',...headers},body:JSON.stringify(body)});
  const login=async role=>{const response=await request('/api/team/login',{username:`fixture.${role}`,password:'synthetic-password-2026'},{origin:base,'x-panel-session':'cookie'});assert.equal(response.status,200);return response.headers.get('set-cookie').split(';')[0];};
  const operator=await login('operator'),admin=await login('admin'),before=structuredClone(c.store.state);
  for(const url of ['/api/leads/deletion/preview','/api/leads/deletion']){assert.equal((await request(url,c.input())).status,401);assert.equal((await request(url,c.input(),{cookie:operator,origin:base})).status,403);}
  const response=await request('/api/leads/deletion/preview',c.input(),{cookie:admin,origin:base});assert.equal(response.status,200);const plan=await response.json();
  const body={planId:plan.planId,confirmed:true};for(const headers of [{cookie:admin},{cookie:admin,origin:'https://other.example'},{cookie:admin,origin:base,'sec-fetch-site':'cross-site'}])assert.equal((await request('/api/leads/deletion',body,headers)).status,403);
  assert.deepEqual(c.store.state,before);assert.equal((await request('/api/leads/deletion',body,{cookie:admin,origin:base})).status,200);assert.equal(c.store.state.leads.length,116);
});
