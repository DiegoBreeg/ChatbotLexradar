import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createHandler } from '../src/app.js';
import { ActivationService } from '../src/activation/service.js';
import { createActivationLimiter } from '../src/activation-rate-limit.js';

async function fixture(t, extra = {}) {
  const dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'activation-http-'));
  const activation = new ActivationService({ dataDir }).load();
  const service = { status: () => ({ ok: true }), importLeads: leads => ({ inserted: leads.length }) };
  const config = { activationEnabled: true, adminToken: 'legacy-admin', bridgeToken: 'legacy-bridge', ...extra.config };
  const server = http.createServer(createHandler({ service, config, activation, ...(extra.activationLimiter ? { activationLimiter: extra.activationLimiter } : {}) }));
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(async () => {
    await new Promise(resolve => { server.close(resolve); server.closeAllConnections(); });
    fs.rmSync(dataDir, { recursive: true, force: true });
  });
  const base = `http://127.0.0.1:${server.address().port}`;
  const activate = body => fetch(`${base}/connector/activate`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: typeof body === 'string' ? body : JSON.stringify(body) });
  const request = (token, role = 'admin', publicIngress = true) => fetch(`${base}${role === 'admin' ? '/api/status' : '/api/v1/leads/import'}`, {
    method: role === 'admin' ? 'GET' : 'POST',
    headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json', ...(publicIngress ? { 'x-connector-public': '1' } : {}) },
    ...(role === 'bridge' ? { body: JSON.stringify({ leads: [] }) } : {})
  });
  return { activation, activate, request };
}

test('HTTP activation is one-use, uncached, role-scoped and revocable', async t => {
  const { activation, activate, request } = await fixture(t);
  const { code } = activation.issue();
  const response = await activate({ code, installationId: 'installation_http_A' });
  assert.equal(response.status, 201);
  assert.equal(response.headers.get('cache-control'), 'no-store');
  const credentials = await response.json();
  assert.deepEqual(Object.keys(credentials).sort(), ['adminToken', 'bridgeToken', 'installationId']);
  assert.equal((await activate({ code, installationId: 'installation_http_B' })).status, 401);
  assert.equal((await request(credentials.adminToken)).status, 200);
  assert.equal((await request(credentials.bridgeToken, 'bridge')).status, 200);
  assert.equal((await request(credentials.bridgeToken)).status, 401);
  assert.equal((await request(credentials.adminToken, 'bridge')).status, 401);
  activation.revoke(credentials.installationId);
  assert.equal((await request(credentials.adminToken)).status, 401);
  assert.equal((await request(credentials.bridgeToken, 'bridge')).status, 401);
});

test('public ingress rejects shared legacy credentials while private routes preserve them', async t => {
  const { request } = await fixture(t);
  assert.equal((await request('legacy-admin')).status, 401);
  assert.equal((await request('legacy-bridge', 'bridge')).status, 401);
  assert.equal((await request('legacy-admin', 'admin', false)).status, 200);
  assert.equal((await request('legacy-bridge', 'bridge', false)).status, 200);
});

test('activation can be disabled, validates JSON and caps request size', async t => {
  const disabled = await fixture(t, { config: { activationEnabled: false } });
  assert.equal((await disabled.activate({})).status, 404);
  const enabled = await fixture(t);
  assert.equal((await enabled.activate('null')).status, 400);
  assert.equal((await enabled.activate('[]')).status, 400);
  assert.equal((await enabled.activate('{')).status, 400);
  assert.equal((await enabled.activate({ code: 'x'.repeat(4100) })).status, 413);
});

test('HTTP activation throttles attempts and recovers after its window', async t => {
  let now = 1000;
  const activationLimiter = createActivationLimiter({ now: () => now, perAddress: 2, windowMs: 1000 });
  const { activate } = await fixture(t, { activationLimiter });
  assert.equal((await activate({})).status, 401);
  assert.equal((await activate({})).status, 401);
  const limited = await activate({});
  assert.equal(limited.status, 429);
  assert.ok(Number(limited.headers.get('retry-after')) > 0);
  now += 1000;
  assert.equal((await activate({})).status, 401);
});

test('rate limiter bounds address cardinality and global attempts', () => {
  let now = 0;
  const limiter = createActivationLimiter({ now: () => now, perAddress: 2, globalLimit: 3, maxAddresses: 2, windowMs: 10 });
  assert.equal(limiter('a'), true);
  assert.equal(limiter('b'), true);
  assert.equal(limiter('c'), false);
  assert.equal(limiter('a'), true);
  assert.equal(limiter('b'), false);
  now = 10;
  assert.equal(limiter('c'), true);
});
