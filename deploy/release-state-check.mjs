import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { DatabaseSync } from 'node:sqlite';

const hash = value => createHash('sha256').update(value).digest('hex');
function readState(directory, isolatedSnapshot) {
  const sqlite = path.join(directory, 'bot-state.sqlite');
  if (!fs.existsSync(sqlite)) return JSON.parse(fs.readFileSync(path.join(directory, 'bot-state.json'), 'utf8'));
  // A stopped bot's snapshot can contain WAL without a usable SHM file. Even a
  // read-only SQLite connection may need to rebuild WAL's shared-memory index,
  // which fails on the publisher's read-only backup mount. Recover/check only a
  // private writable copy. Compare still reads the live database transactionally;
  // copying a running database and WAL would not provide a consistent snapshot.
  let temporary;
  let database;
  try {
    let databaseFile = sqlite;
    if (isolatedSnapshot) {
      temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'lexradar-release-state-'));
      fs.chmodSync(temporary, 0o700);
      databaseFile = path.join(temporary, 'bot-state.sqlite');
      for (const suffix of ['', '-wal', '-shm']) {
        const source = sqlite + suffix;
        if (!fs.existsSync(source)) continue;
        const destination = databaseFile + suffix;
        fs.copyFileSync(source, destination);
        fs.chmodSync(destination, 0o600);
      }
    }
    database = new DatabaseSync(databaseFile, { readOnly: !isolatedSnapshot });
    database.exec('BEGIN DEFERRED');
    assert.equal(database.prepare('PRAGMA integrity_check').get().integrity_check, 'ok');
    assert.equal(database.prepare('PRAGMA foreign_key_check').all().length, 0);
    const state = JSON.parse(database.prepare("SELECT value FROM metadata WHERE key='root'").get().value);
    const layout = JSON.parse(database.prepare("SELECT value FROM metadata WHERE key='layout'").get().value);
    for (const collection of layout.arrays) Object.defineProperty(state, collection, {
      value: database.prepare('SELECT data FROM records WHERE collection=? ORDER BY position, record_key').all(collection).map(row => JSON.parse(row.data)), enumerable: true, writable: true
    });
    if (layout.hasConversations) {
      state.attendance.conversations = database.prepare('SELECT record_key, data, has_messages FROM conversations ORDER BY position, record_key').all().map(row => {
        const conversation = JSON.parse(row.data);
        if (row.has_messages) conversation.messages = database.prepare('SELECT data FROM messages WHERE conversation_key=? ORDER BY position, record_key').all(row.record_key).map(item => JSON.parse(item.data));
        return conversation;
      });
    }
    database.exec('COMMIT');
    return state;
  } finally {
    try { database?.close(); }
    finally { if (temporary) fs.rmSync(temporary, { recursive: true, force: true }); }
  }
}

function metadata(directory, isolatedSnapshot) {
  const state = readState(directory, isolatedSnapshot);
  assert.equal(state.schemaVersion, 1);
  const collections = {
    leads: state.leads, models: state.messageModels || [], campaigns: state.campaigns,
    jobs: state.jobs, instances: state.instances, conversations: state.attendance?.conversations || [], users: state.teamUsers || []
  };
  const identities = {};
  const counts = {};
  for (const [name, items] of Object.entries(collections)) {
    assert.ok(Array.isArray(items), 'Invalid preserved collection');
    identities[name] = items.map(item => JSON.stringify([typeof item.id, item.id])).sort();
    counts[name] = items.length;
  }
  counts.messages = collections.conversations.reduce((sum, item) => sum + (item.messages?.length || 0), 0);
  const messages = collections.conversations.flatMap(conversation => (conversation.messages || []).map(message => JSON.stringify([conversation.id, message.id]))).sort();
  const modelHashes = Object.fromEntries(collections.models.map(model => [model.id, hash(JSON.stringify(model))]));
  const userHashes = Object.fromEntries(collections.users.map(user => [user.id, hash(JSON.stringify({ salt: user.salt, passwordHash: user.passwordHash }))]));
  const activationFile = path.join(directory, 'connector-activation', 'credentials.json');
  const activationDigest = fs.existsSync(activationFile) ? hash(fs.readFileSync(activationFile)) : null;
  return { schemaVersion: 1, storage: fs.existsSync(path.join(directory, 'bot-state.sqlite')) ? 'sqlite' : 'json', counts, identities, messages, modelHashes, userHashes, activationDigest };
}

const [mode, directory, expectedFile] = process.argv.slice(2);
assert.ok(['snapshot', 'compare'].includes(mode), 'Select snapshot or compare');
assert.ok(path.isAbsolute(directory || ''), 'Pass an absolute data directory');
const current = metadata(directory, mode === 'snapshot');
if (mode === 'snapshot') {
  // Contains only IDs/hashes, but still private: redirect into a protected backup.
  console.log(JSON.stringify(current));
} else {
  const expected = JSON.parse(fs.readFileSync(expectedFile, 'utf8'));
  assert.equal(expected.schemaVersion, 1);
  for (const [name, ids] of Object.entries(expected.identities)) {
    const actual = new Set(current.identities[name]);
    assert.ok(ids.every(id => actual.has(id)), `Missing preserved ${name}`);
    assert.ok(current.counts[name] >= expected.counts[name], `Reduced preserved ${name}`);
  }
  const messages = new Set(current.messages);
  assert.ok(expected.messages.every(id => messages.has(id)), 'Missing preserved messages');
  for (const [id, digest] of Object.entries(expected.modelHashes)) assert.equal(current.modelHashes[id], digest, 'Message model changed unexpectedly');
  for (const [id, digest] of Object.entries(expected.userHashes)) assert.equal(current.userHashes[id], digest, 'Team credential changed unexpectedly');
  if (expected.activationDigest) assert.equal(current.activationDigest, expected.activationDigest, 'Activation registry changed unexpectedly');
  console.log(JSON.stringify({ ok: true, storage: current.storage, preserved: true, counts: current.counts, modelsPreserved: true, credentialsPreserved: true, realSends: 0 }));
}
