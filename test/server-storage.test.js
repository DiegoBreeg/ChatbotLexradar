import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import net from 'node:net';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { SQLiteStore } from '../src/infra/sqlite-store.js';

test('real server migrates legacy state and restarts with SQLite without losing edits or enabling sends', async t => {
  const directory = await fs.mkdtemp(path.join(os.tmpdir(), 'server-storage-'));
  const legacy = { schemaVersion: 1, revision: 1, leads: [], jobs: [], instances: [], campaigns: [], webhookEvents: [], suppressedPhones: [], audit: [], settings: { companyName: 'Antes da migração' } };
  const original = JSON.stringify(legacy);
  await fs.writeFile(path.join(directory, 'bot-state.json'), original);
  const listener = net.createServer();
  await new Promise(resolve => listener.listen(0, '127.0.0.1', resolve));
  const port = listener.address().port;
  await new Promise(resolve => listener.close(resolve));
  const base = `http://127.0.0.1:${port}`;
  let child;
  async function stop() {
    if (!child || child.exitCode !== null || child.signalCode !== null) return;
    const exited = new Promise(resolve => child.once('exit', resolve));
    child.kill(); await exited;
  }
  t.after(async () => { await stop(); await fs.rm(directory, { recursive: true, force: true }); });
  async function start() {
    child = spawn(process.execPath, ['src/server.js'], {
      cwd: fileURLToPath(new URL('../', import.meta.url)), windowsHide: true,
      env: { ...process.env, HOST: '127.0.0.1', PORT: String(port), BOT_DATA_DIR: directory, BOT_ADMIN_TOKEN: 'synthetic-admin', BOT_BRIDGE_TOKEN: 'synthetic-bridge', BOT_STATE_STORAGE: 'sqlite', DISPATCH_ENABLED: 'false', ATTENDANCE_ENABLED: 'false', PANEL_RETENTION_ENABLED: 'false', CONNECTOR_ACTIVATION_ENABLED: 'false', EVOLUTION_BASE_URL: '', EVOLUTION_API_KEY: '' },
      stdio: ['ignore','pipe','pipe'],
    });
    let diagnostics = '';
    child.stdout.on('data', () => {}); child.stderr.on('data', data => { diagnostics = (diagnostics + data).slice(-2000); });
    const deadline = Date.now() + 15000;
    while (Date.now() < deadline) {
      if (child.exitCode !== null || child.signalCode !== null) throw new Error(`Server exited: ${diagnostics}`);
      try { if ((await fetch(base + '/health', { signal: AbortSignal.timeout(500) })).ok) return; } catch {}
      await new Promise(resolve => setTimeout(resolve, 50));
    }
    throw new Error(`Server did not become ready within 15 seconds: ${diagnostics}`);
  }
  const request = (route, method = 'GET', body) => fetch(base + route, { method, headers: { authorization: 'Bearer synthetic-admin', 'content-type': 'application/json' }, ...(body === undefined ? {} : { body: JSON.stringify(body) }) });
  await start();
  assert.equal((await (await request('/api/settings')).json()).companyName, 'Antes da migração');
  assert.equal((await request('/api/settings', 'PUT', { companyName: 'Depois da migração' })).status, 200);
  const preview = await (await request('/api/retention/preview', 'POST', { from: '2026-11-01', to: '2026-11-04' })).json();
  assert.equal(preview.canConfirm, false);
  assert.equal((await (await request('/api/temperature/settings')).json()).enabled, false);
  await stop(); await start();
  assert.equal((await (await request('/api/settings')).json()).companyName, 'Depois da migração');
  assert.equal((await (await request('/api/status')).json()).dispatchEnabled, false);
  assert.equal((await (await request('/api/attendance/settings')).json()).attendanceEnabled, false);
  assert.equal(await fs.readFile(path.join(directory, 'bot-state.json'), 'utf8'), original);
  await stop();
  const restored = new SQLiteStore(directory); restored.load();
  assert.equal(restored.state.settings.companyName, 'Depois da migração'); restored.close();
});
