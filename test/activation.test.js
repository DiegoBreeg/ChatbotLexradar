import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { ActivationService } from '../src/activation/service.js';

function fixture(t) {
  const dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'activation-'));
  t.after(() => fs.rmSync(dataDir, { recursive: true, force: true }));
  let time = 1700000000000;
  const service = new ActivationService({ dataDir, now: () => time }).load();
  return { service, dataDir, advance: ms => { time += ms; } };
}

test('one-use activation persists only hashes; roles and installations have independent credentials', t => {
  const { service, dataDir } = fixture(t);
  const first = service.issue({ label: 'Computador cliente' });
  const a = service.activate({ code: first.code, installationId: 'installation_device_A' });
  const second = service.issue();
  const b = service.activate({ code: second.code, installationId: 'installation_device_B' });
  const stored = fs.readFileSync(service.file, 'utf8');
  for (const value of [first.code, second.code, a.adminToken, a.bridgeToken, b.adminToken, b.bridgeToken]) assert.equal(stored.includes(value), false);
  assert.equal(service.authenticate('admin', a.adminToken), true);
  assert.equal(service.authenticate('bridge', a.bridgeToken), true);
  assert.equal(service.authenticate('admin', a.bridgeToken), false);
  assert.throws(() => service.activate({ code: first.code, installationId: 'installation_device_C' }), { status: 401 });
  const reloaded = new ActivationService({ dataDir }).load();
  assert.equal(reloaded.authenticate('admin', a.adminToken), true);
  reloaded.revoke(a.installationId);
  assert.equal(service.authenticate('admin', a.adminToken), false);
  assert.equal(service.authenticate('bridge', a.bridgeToken), false);
  assert.equal(service.authenticate('admin', b.adminToken), true);
  assert.equal(JSON.stringify(service.list()).includes('Hash'), false);
});

test('expiry, invalid codes, duplicate installation, and exclusive mutations fail safely', t => {
  const { service, advance } = fixture(t);
  const issued = service.issue({ expiresInMinutes: 1 });
  advance(60000);
  assert.throws(() => service.activate({ code: issued.code, installationId: 'installation_device_A' }), { status: 401 });
  assert.throws(() => service.activate({ code: 'wrong', installationId: 'installation_device_A' }), { status: 401 });
  const first = service.issue();
  service.activate({ code: first.code, installationId: 'installation_device_A' });
  const next = service.issue();
  assert.throws(() => service.activate({ code: next.code, installationId: 'installation_device_A' }), { status: 409 });
  assert.equal(service.activate({ code: next.code, installationId: 'installation_device_B' }).installationId, 'installation_device_B');
  fs.mkdirSync(service.lock);
  assert.throws(() => service.issue(), { status: 503 });
  fs.rmdirSync(service.lock);
  assert.equal(service.authenticate('unknown', 'x'.repeat(43)), false);
});

test('failed persistence never returns credentials and does not consume the code', t => {
  const { service } = fixture(t);
  const issued = service.issue();
  const rename = t.mock.method(fs, 'renameSync', () => { throw Object.assign(new Error('Simulated disk failure'), { code: 'EIO' }); });
  assert.throws(() => service.activate({ code: issued.code, installationId: 'installation_device_A' }), { code: 'EIO' });
  rename.mock.restore();
  assert.equal(fs.existsSync(service.lock), false);
  assert.equal(service.activate({ code: issued.code, installationId: 'installation_device_A' }).installationId, 'installation_device_A');
});
