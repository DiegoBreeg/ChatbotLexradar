import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { SQLiteStore } from '../src/infra/sqlite-store.js';

function fixture(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'lexradar-sqlite-'));
  const stores = [];
  const open = () => { const store = new SQLiteStore(dir); stores.push(store); return store; };
  t.after(() => { for (const store of stores) store.close(); fs.rmSync(dir, { recursive: true, force: true }); });
  return { dir, open };
}

test('SQLite usa WAL/FULL, conserva coleções e persiste entre reinícios', t => {
  const { dir, open } = fixture(t);
  const first = open(); first.load();
  assert.equal(first.db.prepare('PRAGMA journal_mode').get().journal_mode, 'wal');
  assert.equal(first.db.prepare('PRAGMA synchronous').get().synchronous, 2);
  first.update(state => {
    state.leads.push({ id: 'l2', name: 'Bia', phones: ['5511999990002'] }, { id: 'l1', name: 'Ana', phones: ['5511999990001'] });
    state.future = { nested: { preserve: true } };
    state.futureArray = [{ id: 'future-1', other: ['a', 'b'] }, null, 'value'];
    state.attendance = { settings: { extra: true }, conversations: [{ id: 'c1', phone: '5511999990001', messages: [{ id: 'm2', text: 'segunda' }, { id: 'm1', text: 'primeira' }] }] };
  });
  const expected = structuredClone(first.state); first.close();
  const second = open(); second.load();
  assert.deepEqual(second.state, expected);
  assert.equal(second.db.prepare('SELECT count(*) AS count FROM messages').get().count, 2);
  if (process.platform !== 'win32') {
    assert.equal(fs.statSync(dir).mode & 0o777, 0o700);
    assert.equal(fs.statSync(second.file).mode & 0o777, 0o600);
  }
});

test('migração JSON é transacional, preserva campos desconhecidos e não altera nem remove original', t => {
  const { dir, open } = fixture(t);
  const original = {
    schemaVersion: 1, revision: 40, leads: [{ id: 'legacy', name: 'Nome original', unknown: { preserved: true } }], jobs: [{ id: 'j1', status: 'unknown' }],
    instances: [{ id: 'i1', name: 'chip1' }], campaigns: [{ id: 'r1', template: 'Texto revisado' }], webhookEvents: [], suppressedPhones: ['5511999990001', '5511999990001'], audit: [],
    settings: { companyName: 'Empresa' }, messageModels: [{ id: 'm1', version: 3, template: 'Olá {{nome}}' }],
    teamAccess: { users: [{ id: 'u1', passwordHash: 'preserved' }], sessions: [{ id: 's1', tokenHash: 'preserved' }] },
    attendance: { settings: { autoReplyEnabled: false }, unknown: 'conservar', conversations: [{ id: 'c1', instance: 'chip1', phone: '5511999990001', assignment: { actorId: 'u1' }, messages: [{ id: 'inbound', direction: 'inbound', originalAt: '2026-11-04T12:00:00Z', text: 'Original' }] }] },
    futureArray: [{ id: 'future', flag: true }], futureObject: { nested: ['x', 'y'] }
  };
  const bytes = Buffer.from(JSON.stringify(original, null, 2) + '\n');
  fs.writeFileSync(path.join(dir, 'bot-state.json'), bytes);
  fs.writeFileSync(path.join(dir, 'connector-activations.json'), 'external activation file');
  const store = open(); store.load();
  assert.deepEqual(store.state, { ...original, revision: 41 });
  assert.deepEqual(fs.readFileSync(store.legacyFile), bytes);
  assert.deepEqual(fs.readFileSync(store.migrationBackup), bytes);
  assert.equal(fs.readFileSync(path.join(dir, 'connector-activations.json'), 'utf8'), 'external activation file');
  store.update(state => { state.leads[0].name = 'Depois da migração'; });
  store.close();
  // A surviving legacy file is never imported over an initialized database.
  const second = open(); second.load();
  assert.equal(second.state.leads[0].name, 'Depois da migração');
  assert.deepEqual(fs.readFileSync(second.legacyFile), bytes);
});

test('validação rejeita IDs duplicados antes de migrar e deixa o JSON intacto', t => {
  const { dir, open } = fixture(t);
  const bytes = Buffer.from(JSON.stringify({ schemaVersion: 1, leads: [{ id: 'same' }, { id: 'same' }], jobs: [] }));
  fs.writeFileSync(path.join(dir, 'bot-state.json'), bytes);
  const store = open();
  assert.throws(() => store.load(), /duplicado/);
  assert.equal(store.db.prepare('SELECT count(*) AS count FROM metadata').get().count, 0);
  assert.deepEqual(fs.readFileSync(store.legacyFile), bytes);
});

test('mutação inválida e falha SQL restauram memória/commit sem regravar toda a base', t => {
  const { open } = fixture(t);
  const store = open(); store.load();
  store.update(state => { state.leads.push({ id: 'l1', name: 'Original' }); });
  const original = structuredClone(store.state);
  assert.throws(() => store.update(state => { state.leads[0].name = 'Mudança parcial'; throw new Error('mutação recusada'); }), /recusada/);
  assert.deepEqual(store.state, original);
  store.db.exec("CREATE TEMP TRIGGER fail_lead BEFORE UPDATE ON records WHEN NEW.collection='leads' BEGIN SELECT RAISE(ABORT, 'write rejected'); END;");
  assert.throws(() => store.update(state => { state.leads[0].name = 'Não deve persistir'; }), /write rejected/);
  assert.deepEqual(store.state, original);
  const root = JSON.parse(store.db.prepare("SELECT value FROM metadata WHERE key='root'").get().value);
  assert.equal(root.revision, original.revision);
  store.db.exec('DROP TRIGGER fail_lead');
  store.update(state => { state.leads[0].name = 'Confirmado'; });
  assert.equal(store.state.leads[0].name, 'Confirmado');
});

test('remoções, reordenação e mensagens mantêm integridade e ordem de cada coleção', t => {
  const { open } = fixture(t);
  const store = open(); store.load();
  store.update(state => {
    state.leads = [{ id: 'a' }, { id: 'b' }, { id: 'c' }];
    state.temporary = [1, 2];
    state.attendance = { settings: {}, conversations: [{ id: 'c1', messages: [{ id: 'm1' }, { id: 'm2' }] }, { id: 'c2', messages: [{ id: 'm1' }] }] };
  });
  assert.throws(() => store.update(state => { state.attendance.conversations[0].messages.push({ id: 'm1' }); }), /duplicado/);
  store.update(state => {
    state.leads = [state.leads[2], state.leads[0]];
    state.attendance.conversations = [state.attendance.conversations[0]];
    state.attendance.conversations[0].messages.reverse();
    delete state.temporary;
  });
  const expected = structuredClone(store.state);
  store.close();
  const next = open(); next.load();
  assert.deepEqual(next.state, expected);
  assert.equal(next.db.prepare('SELECT count(*) AS count FROM messages').get().count, 2);
  assert.equal(next.db.prepare("SELECT count(*) AS count FROM records WHERE collection='temporary'").get().count, 0);
});

test('10001 leads e 5000 mensagens: alterar um registro escreve só esse registro e metadado', t => {
  const { open } = fixture(t);
  const store = open(); store.load();
  store.update(state => {
    state.leads = Array.from({ length: 10001 }, (_, i) => ({ id: `l${i}`, name: `Contato ${i}`, phones: ['5511999990001'], infractionDescription: 'x'.repeat(300) }));
    state.attendance = { settings: {}, conversations: [{ id: 'c1', phone: '5511999990001', messages: Array.from({ length: 5000 }, (_, i) => ({ id: `m${i}`, text: `Mensagem ${i}`, direction: i % 2 ? 'outbound' : 'inbound' })) }] };
  });
  assert.equal(store.db.prepare("SELECT count(*) AS count FROM records WHERE collection='leads'").get().count, 10001);
  assert.equal(store.db.prepare('SELECT count(*) AS count FROM messages').get().count, 5000);
  const before = store.db.prepare('SELECT total_changes() AS count').get().count;
  store.update(state => { state.leads[5000].name = 'Nome corrigido'; });
  assert.deepEqual(store.lastSaveCounts, { recordsWritten: 1, conversationsWritten: 0, messagesWritten: 0, deleted: 0, metadataWritten: 1 });
  assert.equal(store.db.prepare('SELECT total_changes() AS count').get().count - before, 2);
  store.update(state => { state.attendance.conversations[0].messages[2000].status = 'read'; });
  assert.deepEqual(store.lastSaveCounts, { recordsWritten: 0, conversationsWritten: 0, messagesWritten: 1, deleted: 0, metadataWritten: 1 });
  store.close();
  const restarted = open(); restarted.load();
  assert.equal(restarted.state.leads.length, 10001);
  assert.equal(restarted.state.leads[5000].name, 'Nome corrigido');
  assert.equal(restarted.state.attendance.conversations[0].messages.length, 5000);
  assert.equal(restarted.state.attendance.conversations[0].messages[2000].status, 'read');
});

test('escritor concorrente desatualizado recebe conflito, recarrega e não perde o commit anterior', t => {
  const { open } = fixture(t);
  const first = open(); first.load();
  const second = open(); second.load();
  first.update(state => { state.leads.push({ id: 'confirmed' }); });
  assert.throws(() => second.update(state => { state.leads.push({ id: 'stale' }); }), error => error.status === 409);
  assert.deepEqual(second.state.leads, [{ id: 'confirmed' }]);
  second.update(state => { state.leads.push({ id: 'newer' }); });
  first.load();
  assert.deepEqual(first.state.leads, [{ id: 'confirmed' }, { id: 'newer' }]);
});
