import test from 'node:test';
import assert from 'node:assert/strict';
import { TestSendService } from '../src/services/test-send-service.js';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { SQLiteStore } from '../src/infra/sqlite-store.js';
import { renderTemplate } from '../src/domain/template.js';

function fixture() {
  const store = { state: { instances: [{ id:'line1',name:'test-line',label:'Equipe',state:'open',enabled:true,operationalMode:'primary',dailyLimit:50,sentToday:0 }], leads:[{id:'real-lead'}], campaigns:[{id:'real-campaign'}], jobs:[], suppressedPhones:[],audit:[] }, update(fn) { const before=structuredClone(this.state);try{return fn(this.state);}catch(error){this.state=before;throw error;} } };
  const calls=[];
  const evolution={connectionState:async()=>({instance:{state:'open'}}),sendText:async(...args)=>{calls.push(args);return {key:{id:'test-external-id'}};}};
  const service=new TestSendService({store,evolution,clock:()=>new Date('2026-11-06T18:00:00Z')});
  const input={instanceId:'line1',phone:'(31) 99999-2222',message:'Mensagem de teste',confirmed:true,requestId:'request-test-00000001'};
  return {store,evolution,service,input,calls};
}

test('preview normalizes a single personal recipient without creating a lead or job',()=>{
  const c=fixture(),before=structuredClone(c.store.state);
  const preview=c.service.preview(c.input);
  assert.equal(preview.phone,'5531999992222');assert.equal(preview.message,c.input.message);
  assert.deepEqual(c.store.state,before);assert.equal(c.calls.length,0);
});

test('saved-model preview fills contact and attendant variables while keeping the personal recipient',async()=>{
  const c=fixture();c.store.state.leads[0]={id:'real-lead',name:'Ana Souza',type:'infraction',infractionDescription:'Estacionar em local proibido',phones:['5531999997777']};
  const template='Olá {{primeiro_nome}}, meu nome é {{nome_atendente}}. Infração: {{descricao_infracao}}.';
  const botService={previewMessage(leadId,sender,_continuation,modelId,version){assert.equal(leadId,'real-lead');assert.equal(modelId,'m1');assert.equal(version,2);return {message:renderTemplate(template,c.store.state.leads[0],{senderName:sender,strict:true})};}};
  const service=new TestSendService({store:c.store,evolution:c.evolution,botService});
  const preview=service.preview({...c.input,modelId:'m1',modelVersion:2,leadId:'real-lead',senderName:'Edmilson',message:template});
  assert.equal(preview.message,'Olá Ana, meu nome é Edmilson. Infração: Estacionar em local proibido.');
  assert.equal(preview.phone,'5531999992222');
  await service.send({...c.input,phone:preview.phone,message:preview.message},'admin1');
  assert.equal(c.calls[0][1],'5531999992222');assert.notEqual(c.calls[0][1],c.store.state.leads[0].phones[0]);
});

test('pasted templates resolve aliases from real data and missing values get actionable labels',()=>{
  const c=fixture();c.store.state.leads[0]={id:'real-lead',name:'Ana Souza',plate:'ABC1D23',type:'infraction',noticeNumber:'AIT-123'};
  const preview=c.service.preview({...c.input,leadId:'real-lead',senderName:'Edmilson',message:'{{nome_cliente}} · {{placa_veiculo}} · {{numero_ait}}'});
  assert.equal(preview.message,'Ana Souza · ABC1D23 · AIT-123');
  assert.throws(()=>c.service.preview({...c.input,leadId:'real-lead',senderName:'Edmilson',message:'{{valor_multa}}'}),/Faltam dados para preencher: valor da multa/);
  assert.equal(c.calls.length,0);
});

test('contact search is bounded, filters model type and never exposes recipient phone fields',()=>{
  const c=fixture();c.store.state.leads=Array.from({length:60},(_,i)=>({id:`lead-${i}`,name:`Contato ${i}`,plate:`ABC${i}`,type:i<55?'infraction':'process',phones:['5531999997777']}));
  const result=c.service.contacts({type:'infraction'});assert.equal(result.items.length,50);assert.equal(result.total,55);assert.equal(JSON.stringify(result).includes('phones'),false);
  const searched=c.service.contacts({type:'process',search:'Contato 59'});assert.equal(searched.items.length,1);assert.equal(searched.items[0].id,'lead-59');
});

test('manual test sends exactly once without creating campaign jobs and replays the saved result',async()=>{
  const c=fixture(),leads=structuredClone(c.store.state.leads),campaigns=structuredClone(c.store.state.campaigns);
  const result=await c.service.send(c.input,'admin1');
  assert.equal(result.status,'sent');assert.deepEqual(c.calls,[['test-line','5531999992222','Mensagem de teste']]);
  assert.equal((await c.service.send(c.input,'admin1')).id,result.id);
  assert.equal(c.calls.length,1);assert.deepEqual(c.store.state.jobs,[]);
  assert.deepEqual(c.store.state.leads,leads);assert.deepEqual(c.store.state.campaigns,campaigns);
  assert.equal(c.store.state.instances[0].sentToday,1);
  assert.equal(JSON.stringify(c.store.state.audit).includes('5531999992222'),false);
});

test('concurrent clicks share one provider request and another request on that line is rejected',async()=>{
  const c=fixture();let finish;c.evolution.sendText=async(...args)=>{c.calls.push(args);return new Promise(resolve=>{finish=resolve;});};
  const a=c.service.send(c.input,'admin1');const b=c.service.send(c.input,'admin1');
  await new Promise(resolve=>setImmediate(resolve));
  await assert.rejects(c.service.send({...c.input,requestId:'different-request-001'},'admin1'),/Aguarde/);
  finish({key:{id:'id'}});assert.deepEqual(await a,await b);assert.equal(c.calls.length,1);
});

test('ambiguous provider failure persists unknown, hides provider details and never retries',async()=>{
  const c=fixture();c.evolution.sendText=async()=>{c.calls.push('attempt');throw Error('private-apikey-not-for-client');};
  const result=await c.service.send(c.input,'admin1');assert.equal(result.status,'unknown');
  assert.equal(JSON.stringify(result).includes('private-apikey'),false);
  const restarted=new TestSendService({store:c.store,evolution:c.evolution});
  assert.equal((await restarted.send(c.input,'admin1')).status,'unknown');assert.equal(c.calls.length,1);
});

test('restart marks an interrupted request unknown without resending it',async()=>{
  const c=fixture();await c.service.send(c.input,'admin1');c.store.state.testMessages[0].status='sending';
  const restarted=new TestSendService({store:c.store,evolution:c.evolution});
  assert.equal((await restarted.send(c.input,'admin1')).status,'unknown');assert.equal(c.calls.length,1);
});

test('SQLite preserves the test result across database close/reopen and prevents a duplicate send',async t=>{
  const directory=fs.mkdtempSync(path.join(os.tmpdir(),'personal-test-sqlite-'));
  let store=new SQLiteStore(directory);store.load();
  const c=fixture();store.update(state=>Object.assign(state,c.store.state));
  t.after(()=>{store.close();fs.rmSync(directory,{recursive:true,force:true});});
  await new TestSendService({store,evolution:c.evolution}).send(c.input,'admin1');store.close();
  store=new SQLiteStore(directory);store.load();
  assert.equal((await new TestSendService({store,evolution:c.evolution}).send(c.input,'admin1')).status,'sent');
  assert.equal(c.calls.length,1);assert.equal(store.state.leads.length,1);assert.equal(store.state.jobs.length,0);
});

test('confirmation, one phone, completed variables and suppression are enforced before sending',async()=>{
  const c=fixture();
  for(const change of [{confirmed:false},{phone:'31999992222,31999993333'},{phone:'abc31999992222'},{message:'Olá {{nome}}'},{message:'a'.repeat(4097)},{requestId:'short'},{instanceId:'absent'}])await assert.rejects(c.service.send({...c.input,...change},'admin1'));
  c.store.state.suppressedPhones.push('5531999992222');await assert.rejects(c.service.send(c.input,'admin1'),/bloqueado/);
  assert.equal(c.calls.length,0);assert.equal(c.store.state.testMessages,undefined);
});

test('request IDs cannot be reused with different content',async()=>{
  const c=fixture();await c.service.send(c.input,'admin1');
  await assert.rejects(c.service.send({...c.input,message:'changed'},'admin1'),error=>error.status===409);
  assert.equal(c.calls.length,1);
});

test('closed and newly removed lines are rejected after health checking',async()=>{
  const c=fixture();c.evolution.connectionState=async()=>({instance:{state:'close'}});
  await assert.rejects(c.service.send(c.input,'admin1'),/conectada/);
  c.evolution.connectionState=async()=>{c.store.state.instances[0].deletedAt='now';return {instance:{state:'open'}};};
  await assert.rejects(c.service.send(c.input,'admin1'),/cadastrada/);assert.equal(c.calls.length,0);
});

test('daily cap and ten-test minute limit prevent additional provider sends',async()=>{
  const c=fixture();c.store.state.instances[0].dailyLimit=1;
  await c.service.send(c.input,'admin1');
  await assert.rejects(c.service.send({...c.input,requestId:'request-test-00000002'},'admin1'),/diário/);
  c.store.state.instances[0].dailyLimit=50;
  for(let i=2;i<=10;i++)await c.service.send({...c.input,requestId:`request-test-${String(i).padStart(8,'0')}`},'admin1');
  await assert.rejects(c.service.send({...c.input,requestId:'request-test-00000011'},'admin1'),error=>error.status===429);
  assert.equal(c.calls.length,10);
});

test('known provider rejection does not count as accepted and a persistence failure prevents sending',async()=>{
  const c=fixture();c.evolution.sendText=async()=>{throw Object.assign(Error('private'),{status:400});};
  assert.equal((await c.service.send(c.input,'admin1')).status,'failed');assert.equal(c.store.state.instances[0].sentToday,0);
  c.store.update=()=>{throw Error('disk full');};
  await assert.rejects(c.service.send({...c.input,requestId:'request-test-00000002'},'admin1'),/disk full/);
  assert.equal(c.calls.length,0);
});
