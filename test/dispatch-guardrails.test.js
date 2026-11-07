import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { JsonStore } from '../src/infra/json-store.js';
import { BotService } from '../src/services/bot-service.js';

async function fixture(t, lineCount = 1, leadCount = 2) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dispatch-guardrails-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const store = new JsonStore(dir); store.load();
  let time = Date.now() + 1000;
  const calls = [];
  const evolution = { configured: () => true, createInstance: async () => ({}), sendText: async (...args) => { calls.push(args); return { key: { id: `sent-${calls.length}` } }; } };
  const service = new BotService({ store, evolution, dispatchEnabled: true, clock: () => new Date(time) });
  for (let i = 0; i < lineCount; i++) await service.addInstance(`line${i}`);
  for (const line of store.state.instances) line.state = 'open';
  service.importLeads(Array.from({ length: leadCount }, (_, i) => ({ schemaVersion: 1, dataMode: 'live', sourceId: `lead-${i}`, name: `Cliente ${i}`, phones: [`1199999${String(1000 + i)}`] })));
  service.setLeadPermission(store.state.leads.map(lead => lead.id), 'approved', 'Fixture sem rede');
  const campaign = (lineIndices, leadIndices, extra = {}) => {
    const created = service.createCampaign({ template: 'Olá {{nome}}', instanceIds: lineIndices.map(index => store.state.instances[index].id), minDelayMs: 1000, maxDelayMs: 1000, ...extra });
    service.activateCampaign(created.id, leadIndices.map(index => store.state.leads[index].id));
    return created;
  };
  return { store, service, evolution, calls, campaign, advance: (ms = 1001) => { time += ms; }, clock: () => new Date(time) };
}

test('dez linhas percorrem dois ciclos completos, um lead por linha, sem atropelar intervalo', async t => {
  const c = await fixture(t, 10, 20);
  c.campaign(Array.from({ length: 10 }, (_, i) => i), Array.from({ length: 20 }, (_, i) => i), { routingMode: 'round_robin' });
  for (let i = 0; i < 20; i++) {
    assert.equal(await c.service.tick(), true);
    assert.equal(await c.service.tick(), false, 'intervalo da campanha ainda vigente');
    c.advance();
  }
  assert.deepEqual(c.calls.map(call => call[0]), Array.from({ length: 20 }, (_, i) => `line${i % 10}`));
  assert.equal(new Set(c.calls.map(call => call[1])).size, 20);
});

test('intervalo pertence também à linha compartilhada e permanece após reinício', async t => {
  const c = await fixture(t);
  c.campaign([0], [0]); c.campaign([0], [1]);
  assert.equal(await c.service.tick(), true);
  assert.equal(await c.service.tick(), false);
  const reloaded = new JsonStore(c.store.dataDir); reloaded.load();
  const restarted = new BotService({ store: reloaded, evolution: c.evolution, dispatchEnabled: true, clock: c.clock });
  assert.equal(await restarted.tick(), false);
  c.advance();
  assert.equal(await restarted.tick(), true);
  assert.equal(c.calls.length, 2);
});

test('campanha sem linha disponível não impede outra linha de trabalhar', async t => {
  const c = await fixture(t, 2);
  c.store.state.instances[0].state = 'close';
  const blocked = c.campaign([0], [0]); c.campaign([1], [1]);
  assert.equal(await c.service.tick(), true);
  assert.equal(c.calls[0][0], 'line1');
  assert.equal(blocked.runtimeStatus, 'waiting_instance');
  assert.equal(c.store.state.jobs[0].status, 'queued');
});

test('envio incerto reserva limite diário e não abre espaço para nova mensagem', async t => {
  const c = await fixture(t);
  c.store.state.instances[0].dailyLimit = 1;
  c.campaign([0], [0]); c.campaign([0], [1]);
  c.evolution.sendText = async () => { throw new Error('timeout depois de enviar'); };
  assert.equal(await c.service.tick(), true);
  assert.equal(c.store.state.jobs[0].status, 'unknown');
  assert.equal(c.store.state.instances[0].sentToday, 1);
  c.advance(90000);
  assert.equal(await c.service.tick(), false);
  assert.equal(c.store.state.jobs[1].status, 'queued');
});

test('falha ao salvar reserva não envia e libera a trava do worker', async t => {
  const c = await fixture(t);
  c.campaign([0], [0]);
  const save = c.store.save.bind(c.store);
  c.store.save = () => { throw new Error('disco indisponível'); };
  await assert.rejects(c.service.tick(), /disco indisponível/);
  assert.equal(c.service.processing, false);
  assert.equal(c.calls.length, 0);
  assert.equal(c.store.state.jobs[0].status, 'queued');
  c.store.save = save;
  assert.equal(await c.service.tick(), true);
});

test('rollback concorrente durante envio não perde sua confirmação nem permite duplicação', async t => {
  const c = await fixture(t);
  c.campaign([0], [0]);
  let finish;
  c.evolution.sendText = () => new Promise(resolve => { finish = resolve; });
  const sending = c.service.tick();
  assert.equal(await c.service.tick(), false);
  assert.throws(() => c.service.updateInstance(c.store.state.instances[0].id, { label: 'Não deve persistir', dailyLimit: 0 }), /invalido/);
  finish({ key: { id: 'confirmed' } });
  assert.equal(await sending, true);
  assert.equal(c.store.state.jobs[0].status, 'sent');
  assert.equal(c.store.state.jobs[0].providerMessageId, 'confirmed');
  assert.equal(c.store.state.instances[0].label, 'line0');
  assert.equal(await c.service.tick(), false);
});

test('telefone alterado ou descadastrado depois da preparação bloqueia a mensagem antiga', async t => {
  const c = await fixture(t);
  c.campaign([0], [0]); c.campaign([0], [1]);
  c.store.state.leads[0].phones = ['5511999998888'];
  c.store.state.suppressedPhones.push(c.store.state.jobs[1].phone);
  assert.equal(await c.service.tick(), true);
  assert.equal(c.store.state.jobs.every(job => job.status === 'blocked'), true);
  assert.equal(c.calls.length, 0);
});

test('origem longa exportada pelo conector não colide nem perde a distinção do arquivo/lote', async t => {
  const c = await fixture(t);
  const prefix = 'x'.repeat(100);
  const sourceBatchId = 'b'.repeat(160);
  const sourceFile = `${'pasta/'.repeat(50)}arquivo.pdf`;
  c.service.importLeads(['a', 'b'].map(suffix => ({ schemaVersion: 1, dataMode: 'live', sourceId: prefix + suffix, sourceBatchId, sourceFile, phones: ['11999998888'] })));
  const imported = c.store.state.leads.filter(lead => lead.sourceId.startsWith(prefix));
  assert.equal(imported.length, 2);
  assert.equal(imported[0].sourceBatchId, sourceBatchId);
  assert.equal(imported[0].sourceFile, sourceFile);
});
