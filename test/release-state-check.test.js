import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { SQLiteStore } from '../src/infra/sqlite-store.js';

const helper = fileURLToPath(new URL('../deploy/release-state-check.mjs', import.meta.url));
function fixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'release-state-check-test-'));
  const live = path.join(root, 'live');
  const snapshot = path.join(root, 'snapshot');
  const temporary = path.join(root, 'temporary');
  for (const directory of [live, snapshot, temporary]) fs.mkdirSync(directory);
  const store = new SQLiteStore(live); store.load();
  store.db.exec('PRAGMA wal_checkpoint(TRUNCATE)');
  store.db.exec('PRAGMA wal_autocheckpoint=0');
  store.update(state => {
    state.leads = [{ id: 'wal-lead', name: 'Synthetic' }];
    state.messageModels = [{ id: 'wal-model', template: 'Saved synthetic text' }];
    state.campaigns = [{ id: 'wal-campaign' }];
    state.jobs = [{ id: 'wal-job' }];
    state.instances = [{ id: 'wal-instance' }];
    state.teamUsers = [{ id: 'wal-user', salt: 'synthetic-salt', passwordHash: 'synthetic-password-hash' }];
    state.attendance = { conversations: [{ id: 'wal-conversation', messages: [{ id: 'wal-message', text: 'Synthetic' }] }] };
  });
  assert.ok(fs.statSync(store.file + '-wal').size > 32, 'Fixture must contain an uncheckpointed WAL');
  // Deliberately omit SHM: SQLite needs a writable location to rebuild its index.
  fs.copyFileSync(store.file, path.join(snapshot, 'bot-state.sqlite'));
  fs.copyFileSync(store.file + '-wal', path.join(snapshot, 'bot-state.sqlite-wal'));
  for (const directory of [live, snapshot]) {
    fs.mkdirSync(path.join(directory, 'connector-activation'));
    fs.writeFileSync(path.join(directory, 'connector-activation', 'credentials.json'), '{"synthetic":true}\n');
  }
  // This stale JSON must never replace the current SQLite/WAL state.
  fs.writeFileSync(path.join(snapshot, 'bot-state.json'), '{"schemaVersion":1,"leads":[],"jobs":[],"instances":[],"campaigns":[]}');
  t.after(() => { store.close(); fs.rmSync(root, { recursive: true, force: true }); });
  function run(mode, directory, expectedFile) {
    return spawnSync(process.execPath, [helper, mode, directory, ...(expectedFile ? [expectedFile] : [])], {
      encoding: 'utf8', windowsHide: true,
      env: { ...process.env, TMPDIR: temporary, TEMP: temporary, TMP: temporary },
    });
  }
  return { root, live, snapshot, temporary, store, run };
}
function fingerprint(directory) {
  const entries = [];
  for (const name of fs.readdirSync(directory).sort()) {
    const file = path.join(directory, name); const info = fs.statSync(file);
    entries.push({ name, mode: info.mode, uid: info.uid, gid: info.gid, mtimeMs: info.mtimeMs, ...(info.isDirectory()
      ? { children: fingerprint(file) }
      : { size: info.size, hash: createHash('sha256').update(fs.readFileSync(file)).digest('hex') }) });
  }
  return entries;
}

test('release snapshot recovers WAL without SHM in a private copy, preserving source bytes and metadata', t => {
  const { snapshot, temporary, run } = fixture(t);
  const before = fingerprint(snapshot);
  const result = run('snapshot', snapshot);
  assert.equal(result.status, 0, result.stderr);
  const metadata = JSON.parse(result.stdout);
  assert.equal(metadata.storage, 'sqlite');
  assert.deepEqual(metadata.counts, { leads: 1, models: 1, campaigns: 1, jobs: 1, instances: 1, conversations: 1, users: 1, messages: 1 });
  assert.deepEqual(metadata.identities.leads, ['["string","wal-lead"]']);
  assert.deepEqual(metadata.messages, ['["wal-conversation","wal-message"]']);
  assert.equal(typeof metadata.activationDigest, 'string');
  assert.deepEqual(fingerprint(snapshot), before);
  assert.deepEqual(fs.readdirSync(temporary), []);
});

test('release compare reads a live WAL transaction and still rejects changed preserved models', t => {
  const { root, live, snapshot, temporary, store, run } = fixture(t);
  const before = run('snapshot', snapshot); assert.equal(before.status, 0, before.stderr);
  const expected = path.join(root, 'expected.json'); fs.writeFileSync(expected, before.stdout);
  store.update(state => { state.leads.push({ id: 'later-lead' }); });
  const compare = run('compare', live, expected);
  assert.equal(compare.status, 0, compare.stderr);
  assert.equal(JSON.parse(compare.stdout).counts.leads, 2);
  store.update(state => { state.messageModels[0].template = 'Unexpected edit'; });
  const changed = run('compare', live, expected);
  assert.notEqual(changed.status, 0);
  assert.match(changed.stderr, /Message model changed unexpectedly/);
  assert.deepEqual(fs.readdirSync(temporary), []);
});

test('release snapshot opens checkpointed WAL-mode SQLite without WAL or SHM and leaves backup untouched', t => {
  const { live, snapshot, temporary, store, run } = fixture(t);
  store.db.exec('PRAGMA wal_checkpoint(TRUNCATE)');
  fs.copyFileSync(path.join(live, 'bot-state.sqlite'), path.join(snapshot, 'bot-state.sqlite'));
  fs.unlinkSync(path.join(snapshot, 'bot-state.sqlite-wal'));
  assert.equal(fs.existsSync(path.join(snapshot, 'bot-state.sqlite-shm')), false);
  const before = fingerprint(snapshot);
  const result = run('snapshot', snapshot);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(JSON.parse(result.stdout).counts.leads, 1);
  assert.deepEqual(fingerprint(snapshot), before);
  assert.deepEqual(fs.readdirSync(temporary), []);
});

test('invalid SQLite snapshot fails without changing the source or leaking its private temporary copy', t => {
  const { snapshot, temporary, run } = fixture(t);
  fs.writeFileSync(path.join(snapshot, 'bot-state.sqlite'), 'invalid synthetic SQLite');
  const before = fingerprint(snapshot);
  const result = run('snapshot', snapshot);
  assert.notEqual(result.status, 0);
  assert.deepEqual(fingerprint(snapshot), before);
  assert.deepEqual(fs.readdirSync(temporary), []);
});
