import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import { execFileSync } from 'node:child_process';
import { createBridgeBatches, runBridge, syncBridge } from '../src/bridge.js';
import { extractEligibleLeads } from '../src/integrations/lexradar.js';
import { BotService } from '../src/services/bot-service.js';
import { JsonStore } from '../src/infra/json-store.js';

const MIB = 1024 * 1024;
const configFor = (file, extra = {}) => ({
  bridgeToken: 'test-token', lexradarStatePath: file,
  bridgeMaxStateBytes: 250 * MIB, bridgeMaxLeads: 10000,
  botRemoteUrl: 'http://127.0.0.1:3100', bridgeAllowRemote: false,
  httpTimeoutMs: 1000, bridgeIntervalMs: 30000, ...extra
});
const record = (index, extra = {}) => ({
  id: `record-${index}`, status: 'Finalizado', phones: ['11999991234'],
  batchId: 'batch-origin', sourceFile: 'arquivo-origin.csv', ...extra
});
function fixture(t, records) {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'lexradar-batch-'));
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
  const file = path.join(directory, 'state.json');
  const write = items => fs.writeFileSync(file, JSON.stringify({ settings: { mode: 'live' }, records: items }));
  write(records);
  return { directory, file, write };
}
const confirmed = counts => new Response(JSON.stringify(counts), { status: 200, headers: { 'content-type': 'application/json' } });

test('sync imports 10001 eligible records in bounded batches without a total business cap', async t => {
  const records = Array.from({ length: 10001 }, (_, index) => record(index));
  const { file } = fixture(t, records);
  assert.equal(extractEligibleLeads({ settings: { mode: 'live' }, records }).length, 10001);
  const batches = [];
  const result = await syncBridge(configFor(file), { fetchImpl: async (_url, options) => {
    const leads = JSON.parse(options.body).leads;
    assert.ok(Buffer.byteLength(options.body) < 5 * MIB);
    batches.push(leads);
    return confirmed({ inserted: leads.length, updated: 0, ignored: 0 });
  } });
  assert.deepEqual(batches.map(batch => batch.length), [10000, 1]);
  assert.equal(new Set(batches.flat().map(lead => lead.sourceId)).size, 10001);
  assert.equal(result.eligible, 10001);
  assert.equal(result.inserted, 10001);
  assert.equal(result.batches, 2);
});

test('sync splits 2500 long UTF8 descriptions by serialized bytes and preserves source grouping', async t => {
  const { file } = fixture(t, Array.from({ length: 2500 }, (_, index) => record(index, {
    infractionDescription: 'Á'.repeat(2000)
  })));
  let received = 0; let requests = 0; let transmittedBytes = 0;
  const result = await syncBridge(configFor(file), { fetchImpl: async (_url, options) => {
    const bytes = Buffer.byteLength(options.body, 'utf8');
    assert.ok(bytes < 5 * MIB);
    const leads = JSON.parse(options.body).leads;
    assert.ok(leads.length <= 10000);
    for (const lead of leads) {
      assert.equal(lead.sourceBatchId, 'batch-origin');
      assert.equal(lead.sourceFile, 'arquivo-origin.csv');
      assert.equal(lead.infractionDescription, 'Á'.repeat(2000));
    }
    received += leads.length; transmittedBytes += bytes; requests += 1;
    return confirmed({ inserted: leads.length });
  } });
  assert.equal(received, 2500);
  assert.ok(transmittedBytes > 10 * MIB);
  assert.ok(requests >= 3);
  assert.equal(result.inserted, 2500);
});

test('dry-run counts all large-base records without HTTP or token', async t => {
  const { file } = fixture(t, Array.from({ length: 10001 }, (_, index) => record(index)));
  let requests = 0;
  const result = await syncBridge(configFor(file, { bridgeToken: '', bridgeMaxLeads: 100 }), {
    dryRun: true, fetchImpl: async () => { requests += 1; throw Error('No HTTP allowed'); }
  });
  assert.deepEqual(result, { event: 'bridge.validated', eligible: 10001 });
  assert.equal(requests, 0);
});

test('a lost confirmation resumes next cycle by idempotent source IDs without losing changed earlier records', async t => {
  const records = Array.from({ length: 6 }, (_, index) => record(index, { name: 'Original' }));
  const { directory, file, write } = fixture(t, records);
  const store = new JsonStore(path.join(directory, 'bot'));
  store.load();
  const service = new BotService({ store, evolution: { configured: () => false } });
  let requests = 0;
  const fetchImpl = async (_url, options) => {
    requests += 1;
    const counts = service.importLeads(JSON.parse(options.body).leads);
    if (requests === 2) throw new TypeError('fetch failed');
    return confirmed(counts);
  };
  const config = configFor(file, { bridgeBatchMaxLeads: 2 });
  await assert.rejects(syncBridge(config, { fetchImpl }), /fetch failed/);
  assert.equal(store.state.leads.length, 4);
  assert.equal(requests, 2);
  records[0].name = 'Changed between cycles';
  write(records);
  const result = await syncBridge(config, { fetchImpl });
  assert.equal(result.inserted, 2);
  assert.equal(result.updated, 4);
  assert.equal(store.state.leads.length, 6);
  assert.equal(new Set(store.state.leads.map(lead => lead.sourceKey)).size, 6);
  assert.equal(store.state.leads.find(lead => lead.sourceId === 'record-0').name, 'Changed between cycles');
});

test('single oversized record fails safely without logging its customer contents', async t => {
  const sensitive = 'CLIENT_PRIVATE';
  const { file } = fixture(t, [record(0, { name: sensitive, infractionDescription: 'x'.repeat(2000) })]);
  let requests = 0;
  await assert.rejects(syncBridge(configFor(file, { bridgeBatchMaxBytes: 1024 }), {
    fetchImpl: async () => { requests += 1; return confirmed({ inserted: 1 }); }
  }), error => {
    assert.match(error.message, /registro.*tamanho seguro/);
    assert.ok(!error.message.includes(sensitive));
    assert.ok(!error.message.includes('11999991234'));
    return true;
  });
  assert.equal(requests, 0);
});

test('batch count legacy preference cannot exceed import endpoint 10000 record ceiling', () => {
  assert.throws(() => [...createBridgeBatches([], { maxLeads: 10001 })], /Limites/);
  assert.throws(() => [...createBridgeBatches([], { maxBytes: 5 * MIB })], /Limites/);
  const env = { ...process.env, BRIDGE_MAX_LEADS: '100000' };
  delete env.BRIDGE_BATCH_MAX_LEADS;
  delete env.BRIDGE_BATCH_MAX_BYTES;
  delete env.BRIDGE_MAX_STATE_BYTES;
  const output = execFileSync(process.execPath, ['--input-type=module', '-e',
    `import { getConfig } from ${JSON.stringify(new URL('../src/config.js', import.meta.url).href)}; const c=getConfig(); console.log(JSON.stringify({batch:c.bridgeBatchMaxLeads, bytes:c.bridgeBatchMaxBytes, state:c.bridgeMaxStateBytes}));`
  ], { cwd: os.tmpdir(), env, encoding: 'utf8' });
  assert.deepEqual(JSON.parse(output), { batch: 10000, bytes: 5 * MIB - 1024, state: 250 * MIB });
});

test('cancellation prevents later batches and pre-cancelled dry-run performs no HTTP', async t => {
  const { file } = fixture(t, Array.from({ length: 5 }, (_, index) => record(index)));
  const controller = new AbortController();
  let requests = 0;
  const config = configFor(file, { bridgeBatchMaxLeads: 2 });
  await assert.rejects(syncBridge(config, { signal: controller.signal, fetchImpl: async (_url, options) => {
    requests += 1;
    assert.ok(options.signal instanceof AbortSignal);
    controller.abort();
    return confirmed({ inserted: 2 });
  } }), { name: 'AbortError' });
  assert.equal(requests, 1);
  await assert.rejects(syncBridge(config, { dryRun: true, signal: controller.signal,
    fetchImpl: async () => { requests += 1; }
  }), { name: 'AbortError' });
  assert.equal(requests, 1);
});

async function stalledEndpoint(t) {
  const server = http.createServer(request => request.resume());
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(async () => {
    server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
  });
  return `http://127.0.0.1:${server.address().port}`;
}

test('per-batch deadline aborts a real stalled local HTTP response', async t => {
  const { file } = fixture(t, [record(0)]);
  const botRemoteUrl = await stalledEndpoint(t);
  await assert.rejects(syncBridge(configFor(file, { botRemoteUrl, httpTimeoutMs: 40 })), { name: 'TimeoutError' });
});

test('external cancellation interrupts a real pending local HTTP request', async t => {
  const { file } = fixture(t, [record(0)]);
  const botRemoteUrl = await stalledEndpoint(t);
  const controller = new AbortController();
  const cancel = setTimeout(() => controller.abort(), 40);
  t.after(() => clearTimeout(cancel));
  await assert.rejects(syncBridge(configFor(file, { botRemoteUrl }), { signal: controller.signal }), { name: 'AbortError' });
});

test('bridge loop cancellation interrupts its interval without another request', async t => {
  const { file } = fixture(t, [record(0)]);
  const controller = new AbortController();
  let requests = 0;
  await runBridge(configFor(file), { signal: controller.signal, fetchImpl: async () => {
    requests += 1;
    setTimeout(() => controller.abort(), 10);
    return confirmed({ inserted: 1 });
  } });
  assert.equal(requests, 1);
});

test('HTTP errors and oversized confirmations never echo provider or customer payloads', async t => {
  const { file } = fixture(t, [record(0)]);
  await assert.rejects(syncBridge(configFor(file), { fetchImpl: async () => new Response(
    JSON.stringify({ error: 'CLIENT_PRIVATE_11999991234' }), { status: 503, headers: { 'content-type': 'application/json' } }
  ) }), error => error.message === 'Bot respondeu HTTP 503.');
  await assert.rejects(syncBridge(configFor(file), { fetchImpl: async () => new Response(
    JSON.stringify({ inserted: 1, unexpected: 'CLIENT_PRIVATE'.repeat(10000) }), { status: 200, headers: { 'content-type': 'application/json' } }
  ) }), /confirmacao.*tamanho seguro/);
});
