import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { JsonStore } from '../src/infra/json-store.js';
import { BotService } from '../src/services/bot-service.js';

test('24 registered lines complete two ordered round-robin cycles with schedule, intervals, daily caps and next-day recovery', async t => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'multiline24-'));
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
  const store = new JsonStore(directory); store.load();
  let time = Date.parse('2030-11-04T11:59:59Z'); // 08:59:59 in Sao Paulo.
  const calls = [];
  const service = new BotService({ store, dispatchEnabled: true, clock: () => new Date(time), evolution: {
    configured: () => true, createInstance: async () => ({}),
    sendText: async (line, phone) => { calls.push({ line, phone, at: time }); return { key: { id: `provider-${calls.length}` } }; }
  } });
  for (let index = 0; index < 24; index++) await service.addInstance(`registered-${index}`);
  for (const line of store.state.instances) { line.state = 'open'; line.dailyLimit = 2; }
  service.importLeads(Array.from({ length: 49 }, (_, index) => ({ schemaVersion: 1, dataMode: 'live', sourceId: `large-${index}`, name: `Contato ${index}`, phones: [`1199999${String(1000 + index)}`] })));
  const ids = store.state.leads.map(lead => lead.id);
  service.setLeadPermission(ids, 'approved', 'Synthetic fixture');
  const campaign = service.createCampaign({ name: '24 lines', template: 'Olá {{nome}}', instanceIds: store.state.instances.map(line => line.id), routingMode: 'round_robin', minDelayMs: 1000, maxDelayMs: 1000,
    deliverySchedule: { enabled: true, weekdays: [0, 1, 2, 3, 4, 5, 6], start: '09:00', end: '18:00', timeZone: 'America/Sao_Paulo' }
  });
  service.activateCampaign(campaign.id, ids);
  assert.equal(await service.tick(), false);
  assert.equal(campaign.runtimeStatus, 'waiting_schedule');
  time += 1000;
  for (let index = 0; index < 48; index++) {
    assert.equal(await service.tick(), true);
    assert.equal(await service.tick(), false, 'same clock cannot bypass configured delay');
    time += 1000;
  }
  assert.deepEqual(calls.map(call => call.line), Array.from({ length: 48 }, (_, index) => `registered-${index % 24}`));
  assert.equal(new Set(calls.map(call => call.phone)).size, 48);
  assert.equal(store.state.instances.every(line => line.sentToday === 2), true);
  assert.equal(await service.tick(), false, 'all 24 daily limits reached');
  assert.equal(campaign.runtimeStatus, 'waiting_instance');
  assert.equal(store.state.jobs.filter(job => job.status === 'queued').length, 1);
  time = Date.parse('2030-11-05T12:00:00Z');
  assert.equal(await service.tick(), true);
  assert.equal(calls.at(-1).line, 'registered-0');
  assert.equal(calls.length, 49);
  assert.equal(campaign.status, 'completed');
  assert.equal(campaign.completionStatus, 'completed');
  assert.equal(store.state.jobs.every(job => job.status === 'sent'), true);
});
