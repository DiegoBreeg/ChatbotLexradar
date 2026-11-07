import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { JsonStore } from '../src/infra/json-store.js';
import { BotService } from '../src/services/bot-service.js';
import { renderTemplate } from '../src/domain/template.js';

function fixture() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'routing-'));
  const store = new JsonStore(dir); store.load();
  const calls = [];
  let time = Date.now() + 1000;
  const evolution = { configured: () => true, createInstance: async () => ({}), sendText: async (...args) => { calls.push(args); return { key: { id: 'sent' } }; } };
  const service = new BotService({ store, evolution, dispatchEnabled: true, clock: () => new Date(time) });
  return { store, service, evolution, calls, advance: () => { time += 1001; }, cleanup: () => fs.rmSync(dir, { recursive: true, force: true }) };
}

test('rodizio alterna linhas saudaveis e exclui atendimento/suporte', async () => {
  const ctx = fixture();
  try {
    for (const name of ['chip1', 'chip2', 'suporte']) await ctx.service.addInstance(name);
    for (const line of ctx.store.state.instances) line.state = 'open';
    const [a, b, support] = ctx.store.state.instances; support.role = 'support';
    assert.throws(() => ctx.service.createCampaign({ template: 'Olá', instanceIds: [support.id] }), /nao participam/);
    const campaign = ctx.service.createCampaign({ template: 'Olá {{nome}}', instanceIds: [a.id, b.id], routingMode: 'round_robin', minDelayMs: 1000, maxDelayMs: 1000 });
    ctx.service.importLeads([1, 2, 3].map(n => ({ schemaVersion: 1, sourceId: String(n), dataMode: 'live', name: `Cliente ${n}`, phones: [`1199999100${n}`] })));
    const ids = ctx.store.state.leads.map(l => l.id); ctx.service.setLeadPermission(ids, 'approved', 'teste'); ctx.service.activateCampaign(campaign.id, ids);
    for (let n = 0; n < 3; n++) { await ctx.service.tick(); ctx.advance(); }
    assert.deepEqual(ctx.calls.map(call => call[0]), ['chip1', 'chip2', 'chip1']);
    a.role = 'attendance'; campaign.nextDispatchAt = '';
    assert.equal(ctx.service.chooseInstance(campaign).instance.id, b.id);
  } finally { ctx.cleanup(); }
});

test('falha ambigua e reinicio nao reenviam mensagem automaticamente', async () => {
  const ctx = fixture();
  try {
    await ctx.service.addInstance('chip1'); const line = ctx.store.state.instances[0]; line.state = 'open';
    ctx.service.importLeads([{ schemaVersion: 1, sourceId: '1', dataMode: 'live', name: 'Ana', phones: ['11999991001'] }]);
    const lead = ctx.store.state.leads[0]; ctx.service.setLeadPermission([lead.id], 'approved');
    const campaign = ctx.service.createCampaign({ template: 'Olá', instanceIds: [line.id] }); ctx.service.activateCampaign(campaign.id, [lead.id]);
    ctx.evolution.sendText = async () => { throw new Error('timeout'); };
    await ctx.service.tick(); assert.equal(ctx.store.state.jobs[0].status, 'unknown'); assert.equal(await ctx.service.tick(), false);
    ctx.store.state.jobs[0].status = 'sending';
    new BotService({ store: ctx.store, evolution: ctx.evolution });
    assert.equal(ctx.store.state.jobs[0].status, 'unknown');
  } finally { ctx.cleanup(); }
});

test('aliases e empresa preenchem dados confiaveis e ausencias bloqueiam', () => {
  assert.equal(renderTemplate('{{nome_cliente}} {{placa_veiculo}} {{numero_ait}} {{nome_empresa}}', { name: 'Ana', plate: 'ABC1D23', noticeNumber: 'AIT123' }, { strict: true, companyName: 'Empresa' }), 'Ana ABC1D23 AIT123 Empresa');
  assert.throws(() => renderTemplate('R$ {{valor_multa}}', {}, { strict: true }), /Dados ausentes/);
});

test('mesmo telefone em registros diferentes recebe um unico job por campanha', async () => {
  const ctx = fixture();
  try {
    await ctx.service.addInstance('chip1');
    ctx.service.importLeads([1, 2].map(n => ({ schemaVersion: 1, sourceId: String(n), dataMode: 'live', name: 'Ana', phones: ['11999991001'] })));
    const ids = ctx.store.state.leads.map(lead => lead.id); ctx.service.setLeadPermission(ids, 'approved');
    const campaign = ctx.service.createCampaign({ template: 'Olá', instanceIds: [ctx.store.state.instances[0].id] });
    assert.equal(ctx.service.activateCampaign(campaign.id, ids).created, 1);
    assert.equal(ctx.store.state.jobs.length, 1);
    assert.throws(() => ctx.service.activateCampaign(campaign.id, ids), /inedito/);
  } finally { ctx.cleanup(); }
});
