import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import {JsonStore} from '../src/infra/json-store.js';
import {SQLiteStore} from '../src/infra/sqlite-store.js';
import {BotService} from '../src/services/bot-service.js';
import {ExpansionService} from '../src/services/expansion-service.js';
import {TeamAccessService} from '../src/services/team-access-service.js';
import {createHandler} from '../src/app.js';

async function fixture(t,Store=JsonStore){
  const directory=fs.mkdtempSync(path.join(os.tmpdir(),'campaign-deletion-'));const store=new Store(directory);store.load();const extras=[];
  t.after(()=>{for(const extra of extras)extra.close?.();store.close?.();fs.rmSync(directory,{recursive:true,force:true});});
  let time=Date.parse('2030-11-04T12:00:00Z');const calls=[];
  const evolution={configured:()=>true,createInstance:async()=>({}),sendText:async(...args)=>{calls.push(args);return {key:{id:'synthetic-confirmed'}};}};
  const service=new BotService({store,evolution,dispatchEnabled:true,clock:()=>new Date(time)});
  await service.addInstance('synthetic-line');store.state.instances[0].state='open';
  service.importLeads(Array.from({length:6},(_,i)=>({schemaVersion:1,dataMode:'live',sourceId:`synthetic-${i}`,name:`Pessoa ${i}`,phones:[`1199999${1000+i}`],plate:`ABC1D${20+i}`})));
  service.setLeadPermission(store.state.leads.map(item=>item.id),'approved','Fixture sem rede');
  const campaign=service.createCampaign({name:'Campanha sintética',template:'Olá {{nome}}',instanceIds:[store.state.instances[0].id],minDelayMs:1000,maxDelayMs:1000});
  service.activateCampaign(campaign.id,store.state.leads.map(item=>item.id));
  Object.assign(store.state.jobs[0],{status:'sent',sentAt:new Date(time).toISOString(),providerMessageId:'historical',attempts:1});Object.assign(store.state.jobs[1],{status:'failed',attempts:1});
  service.pauseCampaign(campaign.id);store.save();
  return {store,service,campaign,evolution,calls,extras,input:{expectedConfigurationVersion:1},advance:ms=>time+=ms};
}

for(const Store of [JsonStore,SQLiteStore])test(`${Store.name}: deleting a paused campaign cancels only its pending jobs and preserves historical reporting after restart`,async t=>{
  const c=await fixture(t,Store),expansion=new ExpansionService({store:c.store,clock:()=>new Date('2030-11-04T13:00:00Z')}),before=structuredClone(c.store.state),dashboard=expansion.dashboard({period:'all'});
  const preview=c.service.previewCampaignDeletion(c.campaign.id,c.input,'admin');assert.equal(preview.pendingToCancel,4);assert.equal(preview.historicalPreserved,2);assert.deepEqual(c.store.state,before);
  const body={...c.input,confirmed:true,reviewToken:preview.reviewToken},result=c.service.deleteCampaign(c.campaign.id,body,'admin');assert.equal(result.pendingCancelled,4);assert.equal(result.historicalPreserved,2);
  assert.equal(c.campaign.status,'archived');assert.ok(c.campaign.deletedAt);assert.equal(c.campaign.configurationVersion,2);
  assert.deepEqual(c.store.state.jobs.slice(0,2),before.jobs.slice(0,2));assert.ok(c.store.state.jobs.slice(2).every(job=>job.status==='cancelled'));
  assert.deepEqual(c.store.state.leads,before.leads);assert.deepEqual(c.store.state.messageModels,before.messageModels);assert.deepEqual(c.store.state.instances,before.instances);
  assert.deepEqual(expansion.dashboard({period:'all'}).totals,dashboard.totals);assert.equal(expansion.remittances({period:'all'}).items.length,0);assert.equal(expansion.remittance(c.campaign.id).status,'archived');
  assert.equal(c.service.deleteCampaign(c.campaign.id,body,'admin').alreadyDeleted,true);assert.equal(c.store.state.jobs.length,6);
  assert.throws(()=>c.service.activateCampaign(c.campaign.id,[c.store.state.leads[0].id]),/excluida/);assert.throws(()=>c.service.setCampaignRouting(c.campaign.id,{routingMode:'primary'}),/excluida/);assert.throws(()=>c.service.resumeCampaign(c.campaign.id),/pausada/);
  c.store.close?.();const loaded=new Store(c.store.dataDir);loaded.load();c.extras.push(loaded);const restarted=new BotService({store:loaded,evolution:c.evolution,dispatchEnabled:true});
  assert.equal(await restarted.tick(),false);assert.equal(c.calls.length,0);assert.equal(loaded.state.campaigns[0].status,'archived');
});

test('campaign deletion rejects stale previews, active or uncertain sends, altered recipients and another actor without mutation',async t=>{
  for(const scenario of ['active','sending','unknown','version','confirmation','forged','actor','expired','queue-changed','campaign-changed'])await t.test(scenario,async t=>{
    const c=await fixture(t);let input={...c.input};
    if(scenario==='active')c.campaign.status='active';if(['sending','unknown'].includes(scenario))c.store.state.jobs[2].status=scenario;if(scenario==='version')input.expectedConfigurationVersion=2;
    if(['active','sending','unknown','version'].includes(scenario)){const before=structuredClone(c.store.state);assert.throws(()=>c.service.previewCampaignDeletion(c.campaign.id,input,'admin'));assert.deepEqual(c.store.state,before);return;}
    const preview=c.service.previewCampaignDeletion(c.campaign.id,input,'admin'),body={...input,reviewToken:preview.reviewToken,confirmed:true};let actor='admin';
    if(scenario==='confirmation')body.confirmed=false;if(scenario==='forged')body.reviewToken=body.reviewToken.slice(0,-1)+(body.reviewToken.endsWith('0')?'1':'0');if(scenario==='actor')actor='other';if(scenario==='expired')c.advance(300001);if(scenario==='queue-changed')c.store.state.jobs[2].message='Mensagem alterada';if(scenario==='campaign-changed')c.campaign.maxDelayMs=5000;
    const before=structuredClone(c.store.state);assert.throws(()=>c.service.deleteCampaign(c.campaign.id,body,actor),error=>error.status===409);assert.deepEqual(c.store.state,before);assert.equal(c.calls.length,0);
  });
});

test('draft deletion and completed deletion preserve other campaigns and receipts',async t=>{
  const c=await fixture(t),draft=c.service.createCampaign({name:'Rascunho',template:'Olá {{nome}}',instanceIds:[c.store.state.instances[0].id]});
  const before=structuredClone(c.store.state.jobs),preview=c.service.previewCampaignDeletion(draft.id,{expectedConfigurationVersion:1});assert.equal(preview.pendingToCancel,0);
  c.service.deleteCampaign(draft.id,{expectedConfigurationVersion:1,confirmed:true,reviewToken:preview.reviewToken});assert.deepEqual(c.store.state.jobs,before);assert.equal(c.campaign.status,'paused');
  c.store.update(state=>{for(const job of state.jobs)if(job.status==='queued')job.status='failed';state.campaigns.find(item=>item.id===c.campaign.id).status='completed';});
  const historical=structuredClone(c.store.state.jobs),completed=c.service.previewCampaignDeletion(c.campaign.id,c.input);c.service.deleteCampaign(c.campaign.id,{...c.input,confirmed:true,reviewToken:completed.reviewToken});assert.deepEqual(c.store.state.jobs,historical);
});

test('SQLite failure rolls back archive and cancellations together',async t=>{
  const c=await fixture(t,SQLiteStore),preview=c.service.previewCampaignDeletion(c.campaign.id,c.input),before=structuredClone(c.store.state);
  c.store.db.exec("CREATE TRIGGER reject_archive BEFORE UPDATE ON records WHEN NEW.collection='campaigns' AND json_extract(NEW.data,'$.deletedAt') IS NOT NULL BEGIN SELECT RAISE(ABORT,'synthetic failure'); END;");
  assert.throws(()=>c.service.deleteCampaign(c.campaign.id,{...c.input,confirmed:true,reviewToken:preview.reviewToken}),/synthetic failure/);assert.deepEqual(c.store.state,before);
  const loaded=new SQLiteStore(c.store.dataDir);loaded.load();c.extras.push(loaded);assert.deepEqual(loaded.state,before);
});

test('checking connections never logs out, reconnects or removes any line',async t=>{
  const c=await fixture(t),before=structuredClone(c.store.state.instances);let health=0,logout=0,connect=0,remove=0;
  c.evolution.fetchInstances=async()=>[];c.evolution.connectionState=async()=>{health++;return {instance:{state:'close'}};};c.evolution.logout=async()=>{logout++;};c.evolution.connect=async()=>{connect++;};c.evolution.deleteInstance=async()=>{remove++;};
  await c.service.refreshInstances();assert.equal(health,1);assert.equal(logout,0);assert.equal(connect,0);assert.equal(remove,0);assert.equal(c.store.state.instances[0].enabled,before[0].enabled);assert.equal(c.store.state.instances[0].operationalMode,before[0].operationalMode);
});

test('campaign deletion HTTP requires an administrator and same-origin cookie confirmation',async t=>{
  const c=await fixture(t),team=new TeamAccessService({store:c.store});for(const role of ['admin','operator'])await team.createUser({username:`fixture.${role}`,name:role,role,password:'synthetic-password-2026'},{role:'root'});
  const server=http.createServer(createHandler({service:c.service,team,config:{adminToken:'synthetic-root'}}));await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));t.after(()=>server.close());const base=`http://127.0.0.1:${server.address().port}`;
  const request=(url,method,body,headers={})=>fetch(base+url,{method,headers:{'content-type':'application/json',...headers},body:JSON.stringify(body)});
  const login=async role=>{const response=await request('/api/team/login','POST',{username:`fixture.${role}`,password:'synthetic-password-2026'},{origin:base,'x-panel-session':'cookie'});assert.equal(response.status,200);return response.headers.get('set-cookie').split(';')[0];};
  const operator=await login('operator'),admin=await login('admin'),route=`/api/campaigns/${c.campaign.id}`,before=structuredClone(c.store.state);
  for(const[url,method]of [[route+'/deletion/preview','POST'],[route,'DELETE']]){assert.equal((await request(url,method,c.input)).status,401);assert.equal((await request(url,method,c.input,{cookie:operator,origin:base})).status,403);}
  const response=await request(route+'/deletion/preview','POST',c.input,{cookie:admin,origin:base});assert.equal(response.status,200);const preview=await response.json(),body={...c.input,confirmed:true,reviewToken:preview.reviewToken};
  for(const headers of [{cookie:admin},{cookie:admin,origin:'https://other.example'},{cookie:admin,origin:base,'sec-fetch-site':'cross-site'}])assert.equal((await request(route,'DELETE',body,headers)).status,403);
  assert.deepEqual(c.store.state,before);assert.equal((await request(route,'DELETE',body,{cookie:admin,origin:base})).status,200);assert.equal(c.store.state.campaigns[0].status,'archived');assert.equal(c.calls.length,0);
});
