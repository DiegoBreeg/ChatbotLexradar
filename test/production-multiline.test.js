import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { JsonStore } from '../src/infra/json-store.js';
import { BotService } from '../src/services/bot-service.js';

test('15 linhas: rodizio respeita funcao alterada, desconexao e limite; reconexao retoma fila', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'multiline-'));
  try {
    const store = new JsonStore(dir); store.load();
    const calls = [];
    const evolution = {
      configured: () => true,
      createInstance: async () => ({}),
      sendText: async (instance, phone) => { calls.push({ instance, phone }); return { key: { id: `mock-${calls.length}` } }; }
    };
    let time = Date.now() + 1000;
    const service = new BotService({ store, evolution, dispatchEnabled: true, clock: () => new Date(time) });
    for (let i = 0; i < 15; i++) await service.addInstance(`line${i}`);
    const lines = store.state.instances;
    for (const line of lines) { line.state = 'open'; line.dailyLimit = 2; }
    lines[13].role = 'attendance'; lines[14].role = 'support';
    lines[4].state = 'close'; lines[5].dailyLimit = 0;
    const campaign = service.createCampaign({ template: 'Olá {{nome}}', instanceIds: lines.slice(0, 13).map(line => line.id), routingMode: 'round_robin', minDelayMs: 1000, maxDelayMs: 1000 });
    // A line removed from dispatch after campaign creation must also be excluded.
    lines[2].role = 'attendance';
    service.importLeads(Array.from({ length: 21 }, (_, i) => ({ schemaVersion: 1, dataMode: 'live', sourceId: `mock-${i}`, name: `Cliente ${i}`, phones: [`1199999${String(1000 + i)}`] })));
    const ids = store.state.leads.map(lead => lead.id);
    service.setLeadPermission(ids, 'approved', 'Fixture sem rede');
    service.activateCampaign(campaign.id, ids);
    const expected = ['line0', 'line1', 'line3', 'line6', 'line7', 'line8', 'line9', 'line10', 'line11', 'line12'];
    for (let i = 0; i < 20; i++) { assert.equal(await service.tick(), true); time += 1001; }
    assert.deepEqual(calls.map(call => call.instance), [...expected, ...expected]);
    assert.equal(new Set(calls.map(call => call.phone)).size, 20);
    for (const name of expected) assert.equal(lines.find(line => line.name === name).sentToday, 2);
    campaign.nextDispatchAt = '';
    assert.equal(await service.tick(), false);
    assert.equal(campaign.runtimeStatus, 'waiting_instance');
    assert.equal(store.state.jobs.filter(job => job.status === 'queued').length, 1);
    lines[4].state = 'open';
    assert.equal(await service.tick(), true);
    assert.equal(calls.at(-1).instance, 'line4');
    assert.equal(store.state.jobs.every(job => job.status === 'sent'), true);
    assert.equal(calls.some(call => ['line2', 'line5', 'line13', 'line14'].includes(call.instance)), false);
  } finally { fs.rmSync(dir, { recursive: true, force: true }); }
});
