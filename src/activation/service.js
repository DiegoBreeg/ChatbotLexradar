import fs from 'node:fs';
import path from 'node:path';
import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';

const hash = value => createHash('sha256').update(value).digest('hex');
const secret = () => randomBytes(32).toString('base64url');
const initial = () => ({ schemaVersion: 1, codes: [], installations: [] });
function fail(message, status) { throw Object.assign(new Error(message), { status }); }
function validId(value) { return typeof value === 'string' && /^[a-zA-Z0-9_-]{16,128}$/.test(value); }

// All mutations reload under an exclusive filesystem lock. This also protects
// one-use codes when the CLI and HTTP process run at the same time.
export class ActivationService {
  constructor({ dataDir, now = () => Date.now() }) {
    this.dir = path.join(dataDir, 'connector-activation');
    this.file = path.join(this.dir, 'credentials.json');
    this.lock = path.join(this.dir, '.lock');
    this.now = now;
  }

  load() {
    fs.mkdirSync(this.dir, { recursive: true, mode: 0o700 });
    fs.chmodSync(this.dir, 0o700);
    if (!fs.existsSync(this.file)) this.mutate(() => undefined);
    this.read();
    return this;
  }

  read() {
    if (!fs.existsSync(this.file)) return initial();
    const state = JSON.parse(fs.readFileSync(this.file, 'utf8'));
    if (state.schemaVersion !== 1 || !Array.isArray(state.codes) || !Array.isArray(state.installations)
      || state.codes.some(item => !/^[a-f0-9]{64}$/.test(item.codeHash) || !Number.isFinite(item.expiresAt))
      || state.installations.some(item => !validId(item.installationId) || !/^[a-f0-9]{64}$/.test(item.adminHash) || !/^[a-f0-9]{64}$/.test(item.bridgeHash))) throw new Error('Registro de ativacao invalido.');
    return state;
  }

  mutate(action) {
    try { fs.mkdirSync(this.lock, { mode: 0o700 }); }
    catch (error) { if (error.code === 'EEXIST') fail('Registro de ativacao ocupado; tente novamente.', 503); throw error; }
    let temporary;
    try {
      const state = this.read();
      const result = action(state);
      temporary = `${this.file}.${randomBytes(12).toString('hex')}.tmp`;
      const fd = fs.openSync(temporary, 'wx', 0o600);
      try { fs.writeFileSync(fd, JSON.stringify(state) + '\n'); fs.fsyncSync(fd); }
      finally { fs.closeSync(fd); }
      fs.renameSync(temporary, this.file);
      fs.chmodSync(this.file, 0o600);
      // fsync the directory as well: a durable file alone does not guarantee
      // the rename survives a host power loss. Windows cannot open directories.
      if (process.platform !== 'win32') {
        const directory = fs.openSync(this.dir, 'r');
        try { fs.fsyncSync(directory); } finally { fs.closeSync(directory); }
      }
      return result;
    } finally {
      if (temporary && fs.existsSync(temporary)) fs.unlinkSync(temporary);
      fs.rmdirSync(this.lock);
    }
  }

  issue({ label = '', expiresInMinutes = 60 } = {}) {
    if (typeof label !== 'string' || label.length > 200 || /[\u0000-\u001f\u007f-\u009f]/.test(label) || !Number.isInteger(expiresInMinutes) || expiresInMinutes < 1 || expiresInMinutes > 1440) fail('Parametros de emissao invalidos.', 400);
    const code = secret();
    const expiresAt = this.now() + expiresInMinutes * 60000;
    return this.mutate(state => {
      state.codes = state.codes.filter(item => item.expiresAt > this.now());
      if (state.codes.length >= 1000) fail('Limite de codigos pendentes atingido.', 409);
      state.codes.push({ codeHash: hash(code), label, expiresAt });
      return { code, expiresAt: new Date(expiresAt).toISOString() };
    });
  }

  activate({ code, installationId } = {}) {
    if (!validId(installationId) || typeof code !== 'string' || !/^[a-zA-Z0-9_-]{43}$/.test(code)) fail('Codigo de ativacao invalido ou expirado.', 401);
    return this.mutate(state => {
      const codeHash = hash(code);
      const index = state.codes.findIndex(item => item.codeHash === codeHash && item.expiresAt > this.now());
      if (index < 0) fail('Codigo de ativacao invalido ou expirado.', 401);
      if (state.installations.some(item => item.installationId === installationId)) fail('Instalacao ja cadastrada; utilize uma nova identificacao.', 409);
      if (state.installations.length >= 10000) fail('Limite de instalacoes atingido; contate o suporte.', 409);
      const adminToken = secret();
      const bridgeToken = secret();
      const [issued] = state.codes.splice(index, 1);
      state.installations.push({ installationId, label: issued.label, createdAt: new Date(this.now()).toISOString(), revokedAt: null, adminHash: hash(adminToken), bridgeHash: hash(bridgeToken) });
      return { installationId, adminToken, bridgeToken };
    });
  }

  authenticate(role, token) {
    if (!['admin', 'bridge'].includes(role) || typeof token !== 'string' || !/^[a-zA-Z0-9_-]{43}$/.test(token)) return false;
    const candidate = Buffer.from(hash(token), 'hex');
    return this.read().installations.some(item => !item.revokedAt && typeof item[`${role}Hash`] === 'string' && timingSafeEqual(candidate, Buffer.from(item[`${role}Hash`], 'hex')));
  }

  revoke(installationId) {
    if (!validId(installationId)) fail('Identificacao da instalacao invalida.', 400);
    return this.mutate(state => {
      const item = state.installations.find(item => item.installationId === installationId);
      if (!item) return false;
      item.revokedAt ||= new Date(this.now()).toISOString();
      return true;
    });
  }

  list() {
    return this.read().installations.map(({ installationId, label, createdAt, revokedAt }) => ({ installationId, label, createdAt, revokedAt }));
  }
}
