import fs from 'node:fs';
import path from 'node:path';
import { JsonStore } from './json-store.js';
import { SQLiteStore } from './sqlite-store.js';

export function createStateStore(dataDir, mode = 'sqlite') {
  if (!['sqlite', 'json'].includes(mode)) throw new Error('Armazenamento deve ser sqlite ou json.');
  if (mode === 'json' && fs.existsSync(path.join(dataDir, 'bot-state.sqlite'))) throw new Error('Banco SQLite existente. Restaure uma cópia consistente antes de usar o formato legado.');
  return mode === 'sqlite' ? new SQLiteStore(dataDir) : new JsonStore(dataDir);
}
