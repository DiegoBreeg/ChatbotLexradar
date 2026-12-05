import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import { JsonStore } from '../src/infra/json-store.js';
import { SQLiteStore } from '../src/infra/sqlite-store.js';
import { BotService } from '../src/services/bot-service.js';
import { createHandler } from '../src/app.js';
import { TeamAccessService } from '../src/services/team-access-service.js';

async function fixture(t, Store = JsonStore) {
  const directory=fs.mkdtempSync(path.join(os.tmpdir(),'campaign-resend-'));
  const store=new Store(directory);store.load();
  const extraStores=[];
  t.after(()=>{for(const extra of extraStores)extra.close?.();store.close?.();fs.rmSync(directory,{recursive:true,force:true});});
  let time=Date.parse('2030-11-04T12:00:00Z');const calls=[];
  const evolution={configured:()=>true,createInstance:async()=>({}),sendText:async(...args)=>{calls.push({args,at:time});return {key:{id:`synthetic-${calls.length}`}};}};
  const clock=()=>new Date(time),service=new BotService({store,evolution,dispatchEnabled:true,clock});
  for(const name of ['synthetic0','synthetic1','synthetic2'])await service.addInstance(name);
  for(const line of store.state.instances)line.state='open';
  service.importLeads(Array.from({length:30},(_,i)=>({schemaVersion:1,dataMode:'live',sourceId:`synthetic-${i}`,name:`Pessoa ${i}`,phones:[`1199999${1000+i}`],plate:`ABC1D${20+i}`,infractionDescription:'Infração sintética'})));
  service.setLeadPermission(store.state.leads.map(lead=>lead.id),'approved','Somente teste sem rede');
  const model=service.saveModel({name:'Modelo sintético',type:'infraction',template:'Antigo {{nome}}'});
  const input={name:'Original',senderName:'Alexia',modelId:model.id,modelVersion:1,instanceIds:store.state.instances.map(line=>line.id),routingMode:'round_robin',minDelayMs:60000,maxDelayMs:60000,deliverySchedule:{enabled:false}};
  const campaign=service.createCampaign(input);service.activateCampaign(campaign.id,store.state.leads.map(lead=>lead.id));
  for(const [i,job] of store.state.jobs.entries())if(i<5)Object.assign(job,{status:'sent',attempts:1,providerMessageId:`old-${i}`,sentAt:clock().toISOString()});else if(i<8)Object.assign(job,{status:'failed',attempts:1,error:'Falha histórica'});
  service.pauseCampaign(campaign.id);
  const saved=service.saveModel({template:'Olá {{nome}}!\nPlaca {{placa}}, sou {{nome_atendente}}.',expectedVersion:1},model.id);
  const request={...input,name:'Reenvio',modelVersion:saved.version,expectedConfigurationVersion:1,sourceJobIds:store.state.jobs.slice(0,5).map(job=>job.id)};
  return {service,store,campaign,model,saved,input:request,calls,clock,evolution,extraStores,advance:ms=>{time+=ms;}};
}

for(const Store of [JsonStore,SQLiteStore])test(`${Store.name}: real resend creates an independent paused batch, survives restart and preserves all original jobs`,async t=>{
  const c=await fixture(t,Store),before=structuredClone(c.store.state),preview=c.service.previewCampaignResend(c.campaign.id,c.input);
  assert.equal(preview.count,5);assert.equal(preview.pendingExcluded,22);assert.equal(preview.recipients.length,5);
  assert.match(preview.recipients[0].message,/^Olá Pessoa 0!\nPlaca ABC1D20, sou Alexia\.$/);
  assert.deepEqual(c.store.state,before);
  const body={...c.input,confirmed:true,reviewToken:preview.reviewToken},result=c.service.createCampaignResend(c.campaign.id,body);
  assert.equal(result.created,5);assert.equal(result.campaign.status,'paused');assert.equal(result.campaign.sourceCampaignId,c.campaign.id);
  assert.deepEqual(c.store.state.jobs.slice(0,30),before.jobs);assert.deepEqual(c.store.state.campaigns[0],before.campaigns[0]);
  assert.deepEqual(c.store.state.jobs.slice(30).map(job=>job.message),preview.recipients.map(item=>item.message));
  assert.equal(await c.service.tick(),false);assert.equal(c.calls.length,0);
  assert.equal(c.service.createCampaignResend(c.campaign.id,body).alreadyCreated,true);
  assert.throws(()=>c.service.createCampaignResend(c.campaign.id,{...body,senderName:'Outro'}),/confirmacao/);
  assert.throws(()=>c.service.activateCampaign(result.campaign.id,[c.store.state.leads[10].id]),/destinatarios/);
  c.store.save();c.store.close?.();
  const loaded=new Store(c.store.dataDir);loaded.load();c.extraStores.push(loaded);
  const restarted=new BotService({store:loaded,evolution:c.evolution,clock:c.clock,dispatchEnabled:true});
  assert.equal(restarted.createCampaignResend(c.campaign.id,body).alreadyCreated,true);assert.equal(loaded.state.jobs.length,35);
  restarted.resumeCampaign(result.campaign.id,1);
  assert.equal(await restarted.tick(),true);assert.equal(await restarted.tick(),false);c.advance(59999);assert.equal(await restarted.tick(),false);c.advance(1);assert.equal(await restarted.tick(),true);c.advance(60000);assert.equal(await restarted.tick(),true);
  assert.deepEqual(c.calls.map(call=>call.args[0]),['synthetic0','synthetic1','synthetic2']);
  assert.deepEqual(c.calls.map(call=>call.args[2]),preview.recipients.slice(0,3).map(item=>item.message));
  assert.equal(c.calls[1].at-c.calls[0].at,60000);assert.deepEqual(loaded.state.jobs.slice(0,30),before.jobs);
});

test('resend rejects stale, ambiguous, unapproved, suppressed, incompatible and duplicate recipients without mutation',async t=>{
  for(const scenario of ['queued','unknown','sending','unapproved','suppressed','phone','wrong-campaign','duplicate','unchanged','model-type','missing-variable','active','version','pending-resend','same-correction'])await t.test(scenario,async t=>{
    const c=await fixture(t);const job=c.store.state.jobs[0],lead=c.store.state.leads.find(item=>item.id===job.leadId);
    if(['queued','unknown','sending'].includes(scenario))job.status=scenario;
    if(scenario==='unapproved')lead.contactPermission='pending';
    if(scenario==='suppressed')c.store.state.suppressedPhones.push(job.phone);
    if(scenario==='phone')lead.phones=['5511988888888'];
    if(scenario==='wrong-campaign')job.campaignId='other';
    if(scenario==='duplicate')c.input.sourceJobIds.push(job.id);
    if(scenario==='unchanged')job.message=c.service.previewMessage(lead.id,'Alexia','',c.model.id,c.saved.version).message;
    if(scenario==='model-type')lead.type='process';
    if(scenario==='missing-variable'){c.service.saveModel({template:'Olá {{nome}}, processo {{numero_processo}}'},c.model.id);c.input.modelVersion=3;}
    if(scenario==='active')c.campaign.status='active';
    if(scenario==='version')c.input.expectedConfigurationVersion=2;
    if(['pending-resend','same-correction'].includes(scenario)){
      const preview=c.service.previewCampaignResend(c.campaign.id,c.input);c.service.createCampaignResend(c.campaign.id,{...c.input,confirmed:true,reviewToken:preview.reviewToken});
      if(scenario==='same-correction')for(const resend of c.store.state.jobs.slice(30))resend.status='sent';
    }
    const before=structuredClone(c.store.state);assert.throws(()=>c.service.previewCampaignResend(c.campaign.id,c.input));assert.deepEqual(c.store.state,before);assert.equal(c.calls.length,0);
  });
});

test('resend review binds the exact recipients, rendered text, model, configuration and expiry',async t=>{
  for(const scenario of ['confirmation','forged','recipients','model','lead','configuration','expiry','cross-purpose'])await t.test(scenario,async t=>{
    const c=await fixture(t),preview=c.service.previewCampaignResend(c.campaign.id,c.input),body={...c.input,confirmed:true,reviewToken:preview.reviewToken};
    if(scenario==='confirmation')body.confirmed=false;
    if(scenario==='forged')body.reviewToken=preview.reviewToken.slice(0,-1)+(preview.reviewToken.endsWith('0')?'1':'0');
    if(scenario==='recipients')body.sourceJobIds=body.sourceJobIds.slice(1);
    if(scenario==='model')c.service.saveModel({template:'Mudou {{nome}}'},c.model.id);
    if(scenario==='lead')c.store.state.leads[0].name='Nome mudou';
    if(scenario==='configuration')body.maxDelayMs=120000;
    if(scenario==='expiry')c.advance(300001);
    if(scenario==='cross-purpose')body.reviewToken=c.service.previewPendingCampaign(c.campaign.id,c.input).reviewToken;
    const before=structuredClone(c.store.state);assert.throws(()=>c.service.createCampaignResend(c.campaign.id,body),error=>error.status===409);assert.deepEqual(c.store.state,before);assert.equal(c.calls.length,0);
  });
});

test('SQLite resend rolls back both the new campaign and queue if persistence fails',async t=>{
  const c=await fixture(t,SQLiteStore),preview=c.service.previewCampaignResend(c.campaign.id,c.input),before=structuredClone(c.store.state);
  c.store.db.exec("CREATE TRIGGER fixture_reject_resend BEFORE INSERT ON records WHEN NEW.collection='jobs' AND json_extract(NEW.data,'$.sourceJobId') IS NOT NULL BEGIN SELECT RAISE(ABORT,'synthetic disk failure'); END;");
  assert.throws(()=>c.service.createCampaignResend(c.campaign.id,{...c.input,confirmed:true,reviewToken:preview.reviewToken}),/synthetic disk failure/);
  assert.deepEqual(c.store.state,before);const db=new SQLiteStore(c.store.dataDir);db.load();c.extraStores.push(db);assert.deepEqual(db.state,before);assert.equal(c.calls.length,0);
});

test('a resend respects the original schedule until the user explicitly chooses unrestricted delivery',async t=>{
  const c=await fixture(t);c.input.deliverySchedule={enabled:true,timeZone:'America/Sao_Paulo',weekdays:[6],start:'09:00',end:'18:00'};
  const preview=c.service.previewCampaignResend(c.campaign.id,c.input),result=c.service.createCampaignResend(c.campaign.id,{...c.input,confirmed:true,reviewToken:preview.reviewToken});
  c.service.resumeCampaign(result.campaign.id,1);assert.equal(await c.service.tick(),false);assert.equal(c.calls.length,0);
  assert.equal(result.campaign.deliverySchedule.enabled,true);
});

test('real resend HTTP endpoints require administrator access and same-origin cookie confirmation',async t=>{
  const c=await fixture(t),team=new TeamAccessService({store:c.store});
  for(const role of ['admin','operator'])await team.createUser({username:`fixture.${role}`,name:role,role,password:'synthetic-password-2026'},{role:'root'});
  const server=http.createServer(createHandler({service:c.service,team,config:{adminToken:'synthetic-root'}}));await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));t.after(()=>server.close());
  const base=`http://127.0.0.1:${server.address().port}`;
  const request=(route,method='GET',body,headers={})=>fetch(base+route,{method,headers:{'content-type':'application/json',...headers},body:body?JSON.stringify(body):undefined});
  const login=async role=>{const response=await request('/api/team/login','POST',{username:`fixture.${role}`,password:'synthetic-password-2026'},{origin:base,'x-panel-session':'cookie'});assert.equal(response.status,200);return response.headers.get('set-cookie').split(';')[0];};
  const operator=await login('operator'),admin=await login('admin'),url=`/api/campaigns/${c.campaign.id}/resend`,before=structuredClone(c.store.state);
  for(const [route,method]of [[url+'/recipients','GET'],[url+'/preview','POST'],[url,'POST']]){
    assert.equal((await request(route,method,method==='GET'?undefined:c.input)).status,401);
    assert.equal((await request(route,method,method==='GET'?undefined:c.input,{cookie:operator,origin:base})).status,403);
  }
  const candidates=await(await request(url+'/recipients','GET',undefined,{cookie:admin})).json();assert.equal(candidates.recipients.length,8);assert.equal(candidates.pendingExcluded,22);
  const response=await request(url+'/preview','POST',c.input,{cookie:admin,origin:base});assert.equal(response.status,200);const preview=await response.json();
  const body={...c.input,confirmed:true,reviewToken:preview.reviewToken};
  for(const headers of [{cookie:admin},{cookie:admin,origin:'https://other.example'},{cookie:admin,origin:base,'sec-fetch-site':'cross-site'}])assert.equal((await request(url,'POST',body,headers)).status,403);
  assert.deepEqual(c.store.state,before);
  const result=await request(url,'POST',body,{cookie:admin,origin:base});assert.equal(result.status,201);assert.equal((await result.json()).created,5);assert.equal(c.calls.length,0);
  assert.equal((await request(url,'POST',body,{cookie:admin,origin:base})).status,201);assert.equal(c.store.state.jobs.length,35);
});
