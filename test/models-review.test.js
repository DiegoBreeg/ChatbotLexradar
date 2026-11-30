import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { JsonStore } from '../src/infra/json-store.js';
import { BotService } from '../src/services/bot-service.js';

function fixture(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'lexradar-model-review-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const store = new JsonStore(dir); store.load();
  const evolution = { configured: () => true, createInstance: async () => ({}) };
  return { dir, store, service: new BotService({ store, evolution }) };
}

test('a saved model survives reload; edits and deletion never rewrite queued snapshots', async t => {
  const { dir, store, service } = fixture(t);
  const model = service.saveModel({ name: 'Review multa', type: 'infraction', template: 'Olá {{primeiro_nome}}, placa {{placa}}.' });
  service.importLeads([{ schemaVersion: 1, dataMode: 'live', sourceId: 'review-1', phones: ['11999990001'], name: 'Ana Silva', plate: 'ABC1D23' }]);
  const lead = store.state.leads[0];
  service.setLeadPermission([lead.id], 'approved', 'review');
  const { instance } = await service.addInstance('review-line');
  const preview = service.previewMessage(lead.id, '', '', model.id);
  const campaign = service.createCampaign({ modelId: model.id, instanceIds: [instance.id] });
  service.activateCampaign(campaign.id, [lead.id]);
  service.saveModel({ template: 'Novo texto {{nome}}', expectedVersion: model.version }, model.id);
  assert.equal(store.state.jobs[0].message, preview.message);
  service.deleteModel(model.id);
  const loaded = new JsonStore(dir); loaded.load();
  assert.equal(loaded.state.jobs[0].message, preview.message);
  assert.equal(loaded.state.campaigns[0].template, preview.template);
  assert.equal(loaded.state.messageModels.some(item => item.id === model.id), false);
});

test('batch missing variables and empty selections cannot queue partial or all leads', async t => {
  const { store, service } = fixture(t);
  const model = service.saveModel({ name: 'Review required', type: 'infraction', template: 'Placa {{placa}}' });
  service.importLeads([
    { schemaVersion: 1, dataMode: 'live', sourceId: 'review-good', phones: ['11999990001'], name: 'Ana', plate: 'ABC1D23' },
    { schemaVersion: 1, dataMode: 'live', sourceId: 'review-missing', phones: ['11999990002'], name: 'Bia' }
  ]);
  const ids = store.state.leads.map(item => item.id);
  service.setLeadPermission(ids, 'approved', 'review');
  const { instance } = await service.addInstance('review-line');
  const campaign = service.createCampaign({ modelId: model.id, instanceIds: [instance.id] });
  assert.throws(() => service.activateCampaign(campaign.id, []));
  assert.equal(store.state.jobs.length, 0);
  assert.throws(() => service.activateCampaign(campaign.id, ids), /ausentes/);
  assert.equal(store.state.jobs.length, 0);
  assert.equal(campaign.status, 'draft');
});

test('saving invalid placeholders cannot corrupt the previously valid model', t => {
  const { service } = fixture(t);
  const model = service.saveModel({ name: 'Review stable', type: 'process', template: 'Processo {{numero_processo}}' });
  for (const bad of ['{{nome1}}', '{{nome', '{{cpf}}', '{{{nome}}}']) {
    assert.throws(() => service.saveModel({ template: bad }, model.id));
    assert.equal(service.getModel(model.id).template, model.template);
    assert.equal(service.getModel(model.id).version, model.version);
  }
});
