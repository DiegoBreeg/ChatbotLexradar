import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { JsonStore } from '../src/infra/json-store.js';
import { BotService } from '../src/services/bot-service.js';
import { validateTemplate, renderTemplate } from '../src/domain/template.js';
function fixture() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'models-'));
  const store = new JsonStore(dir); store.load();
  const service = new BotService({ store, evolution: { configured: () => true, createInstance: async () => ({}) } });
  return { dir, store, service, cleanup: () => fs.rmSync(dir, { recursive: true, force: true }) };
}
test('models persist edits, deletion does not regenerate defaults, reject stale updates', () => {
  const c = fixture(); try {
    assert.equal(c.service.listModels().length, 4);
    const m = c.service.saveModel({ name: 'Outro', type: 'infraction', template: 'Olá {{nome}} {{placa}}' });
    c.service.saveModel({ name: 'Outro atualizado', expectedVersion: 1 }, m.id);
    assert.throws(() => c.service.saveModel({ template: 'Antigo', expectedVersion: 1 }, m.id), /alterado/);
    for (const model of c.service.listModels()) c.service.deleteModel(model.id);
    const reopened = new JsonStore(c.dir); reopened.load();
    const next = new BotService({ store: reopened, evolution: { configured: () => true } });
    assert.deepEqual(next.listModels(), []);
  } finally { c.cleanup(); }
});
test('model snapshots preserve campaign and jobs after editing or deleting original', async () => {
  const c = fixture(); try {
    await c.service.addInstance('principal');
    c.service.importLeads([{ schemaVersion: 1, dataMode: 'live', sourceId: 'a', name: 'Ana', phones: ['11999991234'], plate: 'ABC1D23', infractionDate: '2026-10-09' }]);
    const lead = c.store.state.leads[0]; c.service.setLeadPermission([lead.id], 'approved', 'teste');
    const model = c.service.saveModel({ name: 'Dados', type: 'infraction', template: '{{nome}} placa {{placa}} em {{data_infracao}}' });
    const preview = c.service.previewMessage(lead.id, '', '', model.id);
    const campaign = c.service.createCampaign({ modelId: model.id, instanceIds: [c.store.state.instances[0].id] });
    c.service.activateCampaign(campaign.id, [lead.id]);
    c.service.saveModel({ template: 'Novo texto' }, model.id);
    assert.equal(c.store.state.jobs[0].message, preview.message);
    c.service.deleteModel(model.id);
    assert.equal(campaign.template, model.template);
    assert.equal(c.store.state.jobs[0].message, preview.message);
    assert.equal(await c.service.tick(), false);
  } finally { c.cleanup(); }
});
test('missing fields and wrong types block entire batch without partial jobs', async () => {
  const c = fixture(); try {
    await c.service.addInstance('principal');
    c.service.importLeads([
      { schemaVersion: 1, dataMode: 'live', sourceId: 'a', name: 'Ana', phones: ['11999991234'], plate: 'ABC1D23' },
      { schemaVersion: 1, dataMode: 'live', sourceId: 'b', name: 'Bia', phones: ['11999991235'] }
    ]);
    const ids = c.store.state.leads.map(l => l.id); c.service.setLeadPermission(ids, 'approved', 'teste');
    const model = c.service.saveModel({ name: 'Placa', type: 'infraction', template: '{{nome}} {{placa}}' });
    const campaign = c.service.createCampaign({ modelId: model.id, instanceIds: [c.store.state.instances[0].id] });
    assert.throws(() => c.service.activateCampaign(campaign.id, []), /Selecione/);
    assert.throws(() => c.service.activateCampaign(campaign.id, ids), /placa/);
    assert.equal(c.store.state.jobs.length, 0); assert.equal(campaign.status, 'draft');
    assert.throws(() => c.service.previewMessage(ids[1], '', '', model.id), /placa/);
    c.store.state.leads[0].type = 'process';
    assert.throws(() => c.service.previewMessage(ids[0], '', '', model.id), /tipo/);
  } finally { c.cleanup(); }
});
test('malformed tokens and rendered overflow rejected; legacy absent value preserved', () => {
  for (const template of ['{{nome1}}', '{{nome}', '{nome}', '{{}}']) assert.throws(() => validateTemplate(template), /malformada/);
  assert.throws(() => renderTemplate('{{nome}}{{nome}}', {name:'a'.repeat(2100)}, { strict:true }), /4096/);
  assert.equal(renderTemplate('Olá {{placa}}', {}), 'Olá ');
});
import http from 'node:http';
import { createHandler } from '../src/app.js';
test('model HTTP CRUD requires admin and preview selects stored model', async (t) => {
  const c = fixture(); t.after(c.cleanup);
  const server = http.createServer(createHandler({ service: c.service, config: { adminToken: 'admin', bridgeToken: 'bridge' } }));
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => server.close());
  const base = `http://127.0.0.1:${server.address().port}`;
  const headers = { authorization: 'Bearer admin', 'content-type': 'application/json' };
  assert.equal((await fetch(`${base}/api/models`)).status, 401);
  assert.equal((await fetch(`${base}/api/models`, {headers:{authorization:'Bearer bridge'}})).status, 401);
  assert.equal((await (await fetch(`${base}/api/models`, {headers})).json()).length, 4);
  assert.ok((await (await fetch(`${base}/api/models/variables`, {headers})).json()).includes('placa'));
  const response = await fetch(`${base}/api/models`, {method:'POST',headers,body:JSON.stringify({name:'Via HTTP',type:'infraction',template:'{{nome}}'})});
  assert.equal(response.status,201); const model = await response.json();
  const updated = await fetch(`${base}/api/models/${model.id}`, {method:'PUT',headers,body:JSON.stringify({template:'Oi {{nome}}',expectedVersion:1})});
  assert.equal(updated.status,200);
  const stale = await fetch(`${base}/api/models/${model.id}`, {method:'PUT',headers,body:JSON.stringify({template:'Antigo',expectedVersion:1})});
  assert.equal(stale.status,409);
  c.service.importLeads([{schemaVersion:1,dataMode:'live',sourceId:'http',name:'Ana',phones:['11999991234']}]);
  const preview = await fetch(`${base}/api/messages/preview`, {method:'POST',headers,body:JSON.stringify({modelId:model.id,leadId:c.store.state.leads[0].id})});
  assert.equal(preview.status,200); assert.equal((await preview.json()).message,'Oi Ana');
  assert.equal(c.store.state.jobs.length,0);
  assert.equal((await fetch(`${base}/api/models/${model.id}`, {method:'DELETE',headers})).status,200);
  assert.equal((await fetch(`${base}/api/models/${model.id}`, {method:'DELETE',headers})).status,404);
});
test('stale model version prevents preview and campaign creation', async () => {
  const c=fixture(); try {
    await c.service.addInstance('principal');
    c.service.importLeads([{schemaVersion:1,dataMode:'live',sourceId:'a',name:'Ana',phones:['11999991234']}]);
    const model=c.service.saveModel({name:'Versao',type:'infraction',template:'{{nome}}'});
    c.service.saveModel({template:'Oi {{nome}}'},model.id);
    assert.throws(()=>c.service.previewMessage(c.store.state.leads[0].id,'','',model.id,1),e=>e.status===409);
    assert.throws(()=>c.service.createCampaign({modelId:model.id,modelVersion:1,instanceIds:[c.store.state.instances[0].id]}),e=>e.status===409);
    assert.equal(c.store.state.campaigns.length,0);
    assert.equal(c.service.previewMessage(c.store.state.leads[0].id,'','',model.id,2).message,'Oi Ana');
  } finally {c.cleanup();}
});
test('legacy imports preserve optional metadata while explicit empty values clear it', () => {
  const c=fixture(); try {
    const legacy={schemaVersion:1,dataMode:'live',sourceId:'mixed',name:'Ana',phones:['11999991234']};
    const rich={...legacy,plate:'ABC1D23',infractionDate:'2026-10-09',infractionTime:'12:00',publicationDate:'2026-10-10',processType:'Administrativo',deadline:'30 dias'};
    c.service.importLeads([rich]);
    c.service.importLeads([legacy]);
    const lead=c.store.state.leads[0];
    for (const field of ['plate','infractionDate','infractionTime','publicationDate','processType','deadline']) assert.equal(lead[field],rich[field]);
    c.service.importLeads([{...legacy,plate:'',infractionDate:''}]);
    assert.equal(lead.plate,''); assert.equal(lead.infractionDate,''); assert.equal(lead.deadline,'30 dias');
    c.service.importLeads([{...legacy,plate:'XYZ9A12',infractionDate:'2026-10-11'}]);
    assert.equal(lead.plate,'XYZ9A12'); assert.equal(lead.infractionDate,'2026-10-11');
  } finally {c.cleanup();}
});
