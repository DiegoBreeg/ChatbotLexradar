import { randomBytes, randomUUID, scrypt, createHash, timingSafeEqual } from 'node:crypto';
import { promisify } from 'node:util';

const derive = promisify(scrypt);
const digest = (value) => createHash('sha256').update(value).digest('hex');
const usernameOf = (value) => typeof value === 'string' ? value.trim().toLowerCase() : '';
const deny = (message, status = 400) => { throw Object.assign(new Error(message), { status }); };
const rootOnly = (actor) => { if (actor?.role !== 'root') deny('Acesso restrito ao administrador principal.', 403); };
const publicUser = ({ id, username, name, role, createdAt }) => ({ id, username, name, role, createdAt });
const options = { N: 16384, r: 8, p: 1, maxmem: 32 * 1024 * 1024 };

export class TeamAccessService {
  constructor({ store, now = () => Date.now() }) {
    this.store = store;
    this.now = now;
    this.attempts = new Map();
    this.pending = 0;
    this.dummySalt = randomBytes(16).toString('hex');
    if (!Array.isArray(store.state.teamUsers)) store.state.teamUsers = [];
    if (!Array.isArray(store.state.teamSessions)) store.state.teamSessions = [];
  }

  listUsers(actor) { rootOnly(actor); return this.store.state.teamUsers.map(publicUser); }

  commit(mutator) {
    const state = this.store.state;
    const previous = { users: structuredClone(state.teamUsers), sessions: structuredClone(state.teamSessions), revision: state.revision };
    try { return this.store.update(mutator); }
    catch (error) {
      // Failed disk persistence must not leave a usable, unpersisted account or session.
      state.teamUsers = previous.users;
      state.teamSessions = previous.sessions;
      state.revision = previous.revision;
      throw error;
    }
  }

  async createUser(input, actor) {
    rootOnly(actor);
    const username = usernameOf(input?.username);
    const name = typeof input?.name === 'string' ? input.name.trim() : username;
    const password = input?.password;
    const role = input?.role || 'operator';
    if (!/^[a-z0-9][a-z0-9._@-]{2,79}$/.test(username) || !name || name.length > 120 || /[\x00-\x1f\x7f]/.test(name)) deny('Nome de usuario invalido.');
    if (typeof password !== 'string' || password.length < 12 || password.length > 256) deny('A senha deve ter entre 12 e 256 caracteres.');
    if (!['operator', 'admin'].includes(role)) deny('Perfil invalido.');
    if (this.store.state.teamUsers.length >= 100) deny('Limite de usuarios atingido.');
    if (this.store.state.teamUsers.some((user) => user.username === username)) deny('Usuario ja cadastrado.', 409);
    const salt = randomBytes(16).toString('hex');
    const passwordHash = (await derive(password, salt, 64, options)).toString('hex');
    let result;
    this.commit((state) => {
      // Recheck after asynchronous derivation to prevent concurrent duplicates.
      if (state.teamUsers.some((user) => user.username === username)) deny('Usuario ja cadastrado.', 409);
      if (state.teamUsers.length >= 100) deny('Limite de usuarios atingido.');
      const user = { id: randomUUID(), username, name, role, salt, passwordHash, createdAt: new Date(this.now()).toISOString() };
      state.teamUsers.push(user);
      result = publicUser(user);
    });
    return result;
  }

  deleteUser(id, actor) {
    rootOnly(actor);
    if (!this.store.state.teamUsers.some((user) => user.id === id)) deny('Usuario nao encontrado.', 404);
    this.commit((state) => {
      state.teamUsers = state.teamUsers.filter((user) => user.id !== id);
      state.teamSessions = state.teamSessions.filter((session) => session.userId !== id);
    });
    return { ok: true };
  }

  async updateAccount(input, actor, address) {
    const user = actor?.id && ['admin', 'operator'].includes(actor.role)
      ? this.store.state.teamUsers.find(item => item.id === actor.id) : null;
    if (!user) deny('Entre com seu acesso individual para alterar sua conta.', 403);
    if (!input || typeof input !== 'object' || Array.isArray(input)) deny('Dados da conta invalidos.');
    const username = input.username === undefined ? user.username : usernameOf(input.username);
    const newPassword = input.newPassword;
    const changesPassword = newPassword !== undefined && newPassword !== '';
    if (!/^[a-z0-9][a-z0-9._@-]{2,79}$/.test(username)) deny('Nome de usuario invalido.');
    if (changesPassword && (typeof newPassword !== 'string' || newPassword.length < 12 || newPassword.length > 256)) deny('A nova senha deve ter entre 12 e 256 caracteres.');
    if (typeof input.currentPassword !== 'string' || !input.currentPassword || input.currentPassword.length > 256) deny('Informe sua senha atual.', 400);
    if (username === user.username && !changesPassword) deny('Informe um novo usuario ou uma nova senha.');
    this.limit(`account:${user.id}`, address);
    const previous = { username: user.username, salt: user.salt, passwordHash: user.passwordHash };
    let salt = previous.salt, passwordHash = previous.passwordHash;
    this.pending += 1;
    try {
      const candidate = await derive(input.currentPassword, previous.salt, 64, options);
      const expected = Buffer.from(previous.passwordHash, 'hex');
      if (expected.length !== candidate.length || !timingSafeEqual(expected, candidate)) deny('Senha atual incorreta.', 401);
      if (changesPassword) {
        salt = randomBytes(16).toString('hex');
        passwordHash = (await derive(newPassword, salt, 64, options)).toString('hex');
      }
    } finally { this.pending -= 1; }
    let principal;
    this.commit(state => {
      // Another password change, rename or deletion during scrypt must win.
      const current = state.teamUsers.find(item => item.id === user.id);
      if (!current || current.username !== previous.username || current.salt !== previous.salt || current.passwordHash !== previous.passwordHash) deny('Seu acesso foi alterado. Entre novamente antes de continuar.', 409);
      if (state.teamUsers.some(item => item.id !== user.id && item.username === username)) deny('Nome de usuario ja esta em uso.', 409);
      current.username = username;
      current.salt = salt;
      current.passwordHash = passwordHash;
      state.teamSessions = state.teamSessions.filter(session => session.userId !== user.id);
      principal = publicUser(current);
    });
    return { principal, reauthenticate: true };
  }

  limit(username, address) {
    const now = this.now();
    for (const [key, value] of this.attempts) if (value.until <= now) this.attempts.delete(key);
    const ip = String(address || 'unknown').slice(0, 200);
    const keys = [[digest(`${username}\0${ip}`), 5], [digest(`ip\0${ip}`), 30]];
    if (keys.some(([key, max]) => (this.attempts.get(key)?.count || 0) >= max) || this.pending >= 8) deny('Muitas tentativas. Aguarde antes de tentar novamente.', 429);
    // Never evict active limits to admit new keys: reject when capacity is full.
    const needed = keys.filter(([key]) => !this.attempts.has(key)).length;
    if (this.attempts.size + needed > 2000) deny('Muitas tentativas. Aguarde antes de tentar novamente.', 429);
    for (const [key] of keys) {
      const entry = this.attempts.get(key) || { count: 0, until: now + 15 * 60 * 1000 };
      entry.count += 1;
      this.attempts.set(key, entry);
    }
  }

  async login(input, address) {
    const username = usernameOf(input?.username).slice(0, 80);
    this.limit(username, address);
    const user = this.store.state.teamUsers.find((item) => item.username === username);
    const validPassword = typeof input?.password === 'string' && input.password.length <= 256;
    const password = validPassword ? input.password : '';
    this.pending += 1;
    let candidate;
    try { candidate = await derive(password, user?.salt || this.dummySalt, 64, options); }
    finally { this.pending -= 1; }
    const expected = Buffer.from(user?.passwordHash || '00'.repeat(64), 'hex');
    if (!user || !validPassword || expected.length !== candidate.length || !timingSafeEqual(expected, candidate)
      || !this.store.state.teamUsers.includes(user)) deny('Usuario ou senha invalidos.', 401);
    const token = randomBytes(32).toString('base64url');
    const expiresAt = this.now() + 8 * 60 * 60 * 1000;
    this.commit((state) => {
      state.teamSessions = state.teamSessions.filter((session) => session.expiresAt > this.now());
      if (state.teamSessions.length >= 1000) deny('Limite de sessoes atingido.', 429);
      state.teamSessions.push({ tokenHash: digest(token), userId: user.id, expiresAt });
    });
    return { token, expiresAt: new Date(expiresAt).toISOString(), principal: publicUser(user) };
  }

  authenticate(token) {
    return this.session(token)?.principal || null;
  }

  session(token) {
    if (typeof token !== 'string' || !/^[A-Za-z0-9_-]{43}$/.test(token)) return null;
    const session = this.store.state.teamSessions.find((item) => item.tokenHash === digest(token) && item.expiresAt > this.now());
    const user = session && this.store.state.teamUsers.find((item) => item.id === session.userId);
    return user ? { principal: publicUser(user), expiresAt: new Date(session.expiresAt).toISOString() } : null;
  }

  logout(token) {
    if (typeof token !== 'string') return { ok: true };
    const hash = digest(token);
    this.commit((state) => { state.teamSessions = state.teamSessions.filter((session) => session.tokenHash !== hash); });
    return { ok: true };
  }
}
