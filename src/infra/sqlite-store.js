import fs from 'node:fs';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';

const initialState = () => ({ schemaVersion: 1, revision: 0, instances: [], leads: [], campaigns: [], jobs: [], webhookEvents: [], suppressedPhones: [], audit: [] });
const own = (object, key, value) => Object.defineProperty(object, key, { value, writable: true, enumerable: true, configurable: true });
const object = value => value !== null && typeof value === 'object' && !Array.isArray(value);

function validate(state) {
  if (!object(state) || state.schemaVersion !== 1) throw new Error('Estado persistente do bot inválido.');
  for (const field of ['instances', 'leads', 'campaigns', 'jobs', 'webhookEvents', 'suppressedPhones', 'audit']) if (!Array.isArray(state[field])) throw new Error(`Coleção persistente inválida: ${field}.`);
  if (object(state.attendance) && Object.hasOwn(state.attendance, 'conversations') && !Array.isArray(state.attendance.conversations)) throw new Error('Conversas persistentes inválidas.');
}

function entries(items, collection) {
  const seen = new Set();
  return items.map((value, position) => {
    const identified = object(value) && Object.hasOwn(value, 'id') && value.id !== null && value.id !== '';
    if (identified && !['string', 'number'].includes(typeof value.id)) throw new Error(`Identificador inválido na coleção ${collection}.`);
    const recordKey = identified ? `id:${typeof value.id}:${value.id}` : `position:${position}`;
    if (seen.has(recordKey)) throw new Error(`Identificador duplicado na coleção ${collection}.`);
    seen.add(recordKey);
    return { recordKey, position, value };
  });
}

function snapshot(state) {
  validate(state);
  const root = {};
  const arrays = [];
  const records = new Map();
  const conversations = new Map();
  const messages = new Map();
  let hasConversations = false;
  for (const [field, value] of Object.entries(state)) {
    if (Array.isArray(value)) {
      arrays.push(field);
      for (const entry of entries(value, field)) records.set(JSON.stringify([field, entry.recordKey]), { collection: field, recordKey: entry.recordKey, position: entry.position, data: JSON.stringify(entry.value) ?? 'null' });
    } else if (field === 'attendance' && object(value) && Array.isArray(value.conversations)) {
      hasConversations = true;
      const settings = {};
      for (const [key, item] of Object.entries(value)) if (key !== 'conversations') own(settings, key, item);
      own(root, field, settings);
      for (const entry of entries(value.conversations, 'attendance.conversations')) {
        if (!object(entry.value) || (Object.hasOwn(entry.value, 'messages') && !Array.isArray(entry.value.messages))) throw new Error('Conversa ou mensagens persistentes inválidas.');
        const body = {};
        for (const [key, item] of Object.entries(entry.value)) if (key !== 'messages') own(body, key, item);
        conversations.set(entry.recordKey, { recordKey: entry.recordKey, position: entry.position, data: JSON.stringify(body), hasMessages: Number(Array.isArray(entry.value.messages)) });
        for (const message of entries(entry.value.messages || [], `mensagens:${entry.recordKey}`)) messages.set(JSON.stringify([entry.recordKey, message.recordKey]), { conversationKey: entry.recordKey, recordKey: message.recordKey, position: message.position, data: JSON.stringify(message.value) ?? 'null' });
      }
    } else own(root, field, value);
  }
  return { root: JSON.stringify(root), layout: JSON.stringify({ arrays, hasConversations }), records, conversations, messages };
}

const equalRecord = (a, b) => Boolean(a && a.position === b.position && a.data === b.data && a.hasMessages === b.hasMessages);

/** Single-process, durable state store. Reads retain the legacy in-memory API;
 * persistence updates individual records/messages in one SQLite transaction. */
export class SQLiteStore {
  constructor(dataDir) {
    this.dataDir = dataDir;
    this.file = path.join(dataDir, 'bot-state.sqlite');
    this.legacyFile = path.join(dataDir, 'bot-state.json');
    this.migrationBackup = path.join(dataDir, 'bot-state.pre-sqlite.json');
    this.state = initialState();
    this.db = null;
    this.loaded = false;
    this.failed = false;
    this.cache = null;
    this.lastSaveCounts = null;
  }

  open() {
    if (this.db) return;
    fs.mkdirSync(this.dataDir, { recursive: true, mode: 0o700 });
    const directory = fs.lstatSync(this.dataDir);
    if (!directory.isDirectory() || directory.isSymbolicLink()) throw new Error('Diretório de dados inválido.');
    fs.chmodSync(this.dataDir, 0o700);
    if (!fs.existsSync(this.file)) {
      const fd = fs.openSync(this.file, 'wx', 0o600); fs.closeSync(fd);
    }
    const stat = fs.lstatSync(this.file);
    if (!stat.isFile() || stat.isSymbolicLink()) throw new Error('Banco de dados inválido.');
    fs.chmodSync(this.file, 0o600);
    this.db = new DatabaseSync(this.file);
    try {
      this.db.exec('PRAGMA busy_timeout=5000; PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; PRAGMA foreign_keys=ON;');
      const version = this.db.prepare('PRAGMA user_version').get().user_version;
      if (version > 1) throw new Error('Versão do banco de dados não suportada.');
      this.db.exec(`
        CREATE TABLE IF NOT EXISTS metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS records (collection TEXT NOT NULL, record_key TEXT NOT NULL, position INTEGER NOT NULL, data TEXT NOT NULL, PRIMARY KEY (collection, record_key));
        CREATE TABLE IF NOT EXISTS conversations (record_key TEXT PRIMARY KEY, position INTEGER NOT NULL, data TEXT NOT NULL, has_messages INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS messages (conversation_key TEXT NOT NULL REFERENCES conversations(record_key) ON DELETE CASCADE, record_key TEXT NOT NULL, position INTEGER NOT NULL, data TEXT NOT NULL, PRIMARY KEY (conversation_key, record_key));
        CREATE INDEX IF NOT EXISTS records_order ON records(collection, position);
        CREATE INDEX IF NOT EXISTS messages_order ON messages(conversation_key, position);
        PRAGMA user_version=1;
      `);
    } catch (error) { this.db.close(); this.db = null; throw error; }
  }

  load() {
    this.open();
    if (this.db.prepare("SELECT value FROM metadata WHERE key='root'").get()) return this.readCommitted();
    let state = initialState();
    if (fs.existsSync(this.legacyFile)) {
      const info = fs.lstatSync(this.legacyFile);
      if (!info.isFile() || info.isSymbolicLink()) throw new Error('Arquivo de migração inválido.');
      const original = fs.readFileSync(this.legacyFile);
      const parsed = JSON.parse(original.toString('utf8'));
      if (!object(parsed) || parsed.schemaVersion !== 1 || !Array.isArray(parsed.leads) || !Array.isArray(parsed.jobs)) throw new Error('Estado persistente do bot inválido para migração.');
      state = { ...initialState(), ...parsed };
      snapshot(state); // Validate every identifier before writing any state.
      if (!fs.existsSync(this.migrationBackup)) fs.writeFileSync(this.migrationBackup, original, { flag: 'wx', mode: 0o600 });
      const backupStat = fs.lstatSync(this.migrationBackup);
      if (!backupStat.isFile() || backupStat.isSymbolicLink()) throw new Error('Cópia de migração inválida.');
      fs.chmodSync(this.migrationBackup, 0o600);
    }
    this.state = state;
    this.cache = { root: null, layout: null, records: new Map(), conversations: new Map(), messages: new Map() };
    this.loaded = true;
    this.failed = false;
    return this.save();
  }

  readCommitted() {
    this.db.exec('BEGIN DEFERRED');
    try {
    const rootRow = this.db.prepare("SELECT value FROM metadata WHERE key='root'").get();
    const layoutRow = this.db.prepare("SELECT value FROM metadata WHERE key='layout'").get();
    if (!rootRow || !layoutRow) throw new Error('Estado do banco de dados incompleto.');
    const state = JSON.parse(rootRow.value);
    const layout = JSON.parse(layoutRow.value);
    if (!object(state) || !Array.isArray(layout.arrays) || layout.arrays.some(key => typeof key !== 'string')) throw new Error('Estrutura do banco de dados inválida.');
    for (const collection of layout.arrays) {
      const values = this.db.prepare('SELECT data FROM records WHERE collection=? ORDER BY position, record_key').all(collection).map(row => JSON.parse(row.data));
      own(state, collection, values);
    }
    if (layout.hasConversations) {
      if (!object(state.attendance)) throw new Error('Configuração persistente de atendimento inválida.');
      const conversations = this.db.prepare('SELECT * FROM conversations ORDER BY position, record_key').all().map(row => {
        const conversation = JSON.parse(row.data);
        if (row.has_messages) conversation.messages = [];
        return { key: row.record_key, conversation };
      });
      const byKey = new Map(conversations.map(item => [item.key, item.conversation]));
      for (const row of this.db.prepare('SELECT conversation_key, data FROM messages ORDER BY conversation_key, position, record_key').all()) {
        const c = byKey.get(row.conversation_key);
        if (!c?.messages) throw new Error('Mensagens sem conversa persistente.');
        c.messages.push(JSON.parse(row.data));
      }
      state.attendance.conversations = conversations.map(item => item.conversation);
    }
    validate(state);
    const cache = snapshot(state);
    this.db.exec('COMMIT');
    this.state = state;
    this.cache = cache;
    this.loaded = true;
    this.failed = false;
    return this.state;
    } catch (error) { try { this.db.exec('ROLLBACK'); } catch { /* Preserve the read failure. */ } throw error; }
  }

  recover(error) {
    try { this.readCommitted(); }
    catch { this.failed = true; }
    throw error;
  }

  save() {
    if (!this.loaded) return this.load();
    if (this.failed) throw new Error('Persistência indisponível; recarregue o estado antes de continuar.');
    let next;
    try {
      this.state.revision = (Number(this.state.revision) || 0) + 1;
      next = snapshot(this.state);
    } catch (error) { return this.recover(error); }
    const counts = { recordsWritten: 0, conversationsWritten: 0, messagesWritten: 0, deleted: 0, metadataWritten: 0 };
    let begun = false;
    try {
      this.db.exec('BEGIN IMMEDIATE'); begun = true;
      const committedRoot = this.db.prepare("SELECT value FROM metadata WHERE key='root'").get()?.value ?? null;
      if (committedRoot !== this.cache.root) throw Object.assign(new Error('Estado alterado por outra instância; confira os dados atualizados antes de repetir.'), { status: 409 });
      const metadata = this.db.prepare('INSERT INTO metadata(key,value) VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value');
      for (const key of ['root', 'layout']) if (this.cache[key] !== next[key]) { metadata.run(key, next[key]); counts.metadataWritten++; }
      const deleteMessage = this.db.prepare('DELETE FROM messages WHERE conversation_key=? AND record_key=?');
      for (const [key, old] of this.cache.messages) if (!next.messages.has(key)) counts.deleted += Number(deleteMessage.run(old.conversationKey, old.recordKey).changes);
      const deleteConversation = this.db.prepare('DELETE FROM conversations WHERE record_key=?');
      for (const [key] of this.cache.conversations) if (!next.conversations.has(key)) counts.deleted += Number(deleteConversation.run(key).changes);
      const deleteRecord = this.db.prepare('DELETE FROM records WHERE collection=? AND record_key=?');
      for (const [key, old] of this.cache.records) if (!next.records.has(key)) counts.deleted += Number(deleteRecord.run(old.collection, old.recordKey).changes);
      const putRecord = this.db.prepare('INSERT INTO records(collection,record_key,position,data) VALUES (?,?,?,?) ON CONFLICT(collection,record_key) DO UPDATE SET position=excluded.position,data=excluded.data');
      for (const [key, row] of next.records) if (!equalRecord(this.cache.records.get(key), row)) { putRecord.run(row.collection, row.recordKey, row.position, row.data); counts.recordsWritten++; }
      const putConversation = this.db.prepare('INSERT INTO conversations(record_key,position,data,has_messages) VALUES (?,?,?,?) ON CONFLICT(record_key) DO UPDATE SET position=excluded.position,data=excluded.data,has_messages=excluded.has_messages');
      for (const [key, row] of next.conversations) if (!equalRecord(this.cache.conversations.get(key), row)) { putConversation.run(row.recordKey, row.position, row.data, row.hasMessages); counts.conversationsWritten++; }
      const putMessage = this.db.prepare('INSERT INTO messages(conversation_key,record_key,position,data) VALUES (?,?,?,?) ON CONFLICT(conversation_key,record_key) DO UPDATE SET position=excluded.position,data=excluded.data');
      for (const [key, row] of next.messages) if (!equalRecord(this.cache.messages.get(key), row)) { putMessage.run(row.conversationKey, row.recordKey, row.position, row.data); counts.messagesWritten++; }
      this.db.exec('COMMIT'); begun = false;
      this.cache = next;
      this.lastSaveCounts = counts;
      return this.state;
    } catch (error) {
      if (begun) { try { this.db.exec('ROLLBACK'); } catch { /* Preserve original failure. */ } }
      return this.recover(error);
    }
  }

  update(mutator) {
    if (!this.loaded) this.load();
    if (this.failed) throw new Error('Persistência indisponível; recarregue o estado antes de continuar.');
    let result;
    try { result = mutator(this.state); }
    catch (error) { return this.recover(error); }
    this.save();
    return result;
  }

  close() {
    if (this.db) { this.db.close(); this.db = null; }
    this.loaded = false;
  }
}
