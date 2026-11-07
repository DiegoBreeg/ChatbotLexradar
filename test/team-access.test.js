import test from 'node:test';
import assert from 'node:assert/strict';
import { TeamAccessService } from '../src/services/team-access-service.js';

const root = { role: 'root' };
function fixture() {
  let now = Date.now();
  const store = { state: {}, update(fn) { fn(this.state); } };
  const service = new TeamAccessService({ store, now: () => now });
  return { store, service, advance: (ms) => { now += ms; } };
}
const input = { username: 'Alexia', name: 'Alexia', password: 'strong-password-2026' };

test('team credentials and sessions persist only hashes, expire and logout', async () => {
  const { service, store, advance } = fixture();
  const user = await service.createUser(input, root);
  assert.equal(user.username, 'alexia');
  assert.equal(user.role, 'operator');
  assert.equal(user.passwordHash, undefined);
  const session = await service.login(input, '127.0.0.1');
  assert.equal(service.authenticate(session.token).id, user.id);
  const state = JSON.stringify(store.state);
  assert.equal(state.includes(input.password), false);
  assert.equal(state.includes(session.token), false);
  const restarted = new TeamAccessService({ store });
  assert.equal(restarted.authenticate(session.token).id, user.id);
  service.logout(session.token);
  assert.equal(service.authenticate(session.token), null);
  const second = await service.login(input, '127.0.0.1');
  advance(8 * 60 * 60 * 1000);
  assert.equal(service.authenticate(second.token), null);
});

test('only root manages users; deleting invalidates every active session', async () => {
  const { service } = fixture();
  await assert.rejects(service.createUser(input, { role: 'admin' }), { status: 403 });
  const user = await service.createUser({ ...input, role: 'admin' }, root);
  assert.throws(() => service.listUsers({ role: 'operator' }), { status: 403 });
  assert.equal(service.listUsers(root)[0].salt, undefined);
  const sessions = await Promise.all([service.login(input, 'a'), service.login(input, 'b')]);
  assert.throws(() => service.deleteUser(user.id, { role: 'admin' }), { status: 403 });
  service.deleteUser(user.id, root);
  for (const session of sessions) assert.equal(service.authenticate(session.token), null);
});

test('generic login failure and limiter for username/IP persist during window', async () => {
  const { service, advance } = fixture();
  await service.createUser(input, root);
  for (let i = 0; i < 5; i++) await assert.rejects(service.login({ ...input, password: 'wrong' }, 'a'), { status: 401, message: 'Usuario ou senha invalidos.' });
  await assert.rejects(service.login(input, 'a'), { status: 429 });
  await assert.rejects(service.login({ username: 'unknown', password: 'wrong' }, 'b'), { status: 401, message: 'Usuario ou senha invalidos.' });
  advance(15 * 60 * 1000);
  assert.ok((await service.login(input, 'a')).token);
});

test('concurrent creation cannot duplicate usernames and rejects invalid roles/passwords', async () => {
  const { service } = fixture();
  const results = await Promise.allSettled([service.createUser(input, root), service.createUser(input, root)]);
  assert.equal(results.filter((item) => item.status === 'fulfilled').length, 1);
  assert.equal(service.listUsers(root).length, 1);
  await assert.rejects(service.createUser({ ...input, username: 'Other', role: 'root' }, root), { status: 400 });
  await assert.rejects(service.createUser({ ...input, username: 'Other', password: 'short' }, root), { status: 400 });
  assert.equal(service.authenticate('garbage'), null);
});

test('null and malformed team payloads never create users or authenticate', async () => {
  const { service } = fixture();
  for (const input of [null, undefined, [], 'text', 123, { username: null, password: {} }]) {
    await assert.rejects(service.createUser(input, root), { status: 400 });
    await assert.rejects(service.login(input, String(Math.random())), { status: 401 });
  }
  assert.deepEqual(service.listUsers(root), []);
});

test('persistence failure rolls back user creation and session creation/deletion', async () => {
  const { service, store } = fixture();
  const update = store.update;
  const breakPersistence = () => { store.update = function(fn) { fn(this.state); throw new Error('Disk unavailable'); }; };
  breakPersistence();
  await assert.rejects(service.createUser(input, root), /Disk unavailable/);
  assert.equal(store.state.teamUsers.length, 0);
  store.update = update;
  const user = await service.createUser(input, root);
  breakPersistence();
  await assert.rejects(service.login(input, 'a'), /Disk unavailable/);
  assert.equal(store.state.teamSessions.length, 0);
  store.update = update;
  const session = await service.login(input, 'a');
  breakPersistence();
  assert.throws(() => service.deleteUser(user.id, root), /Disk unavailable/);
  assert.equal(service.authenticate(session.token).id, user.id);
  assert.throws(() => service.logout(session.token), /Disk unavailable/);
  assert.equal(service.authenticate(session.token).id, user.id);
});

test('users change their own login and password and revoke all their sessions only', async () => {
  const { service, store } = fixture();
  const user = await service.createUser({ ...input, role: 'admin' }, root);
  const other = { username: 'other', password: 'other-password-2026' };
  await service.createUser(other, root);
  const sessions = await Promise.all([service.login(input, 'a'), service.login(input, 'b')]);
  const otherSession = await service.login(other, 'c');
  const result = await service.updateAccount({ username: '  Alexia.Nova  ', currentPassword: input.password, newPassword: 'new-password-2026', role: 'root', id: otherSession.principal.id }, user, 'a');
  assert.equal(result.principal.id, user.id);
  assert.equal(result.principal.username, 'alexia.nova');
  assert.equal(result.principal.role, 'admin');
  assert.equal(result.principal.passwordHash, undefined);
  assert.equal(result.reauthenticate, true);
  for (const session of sessions) assert.equal(service.authenticate(session.token), null);
  assert.equal(service.authenticate(otherSession.token).username, 'other');
  await assert.rejects(service.login(input, 'd'), { status: 401 });
  const fresh = await service.login({ username: 'alexia.nova', password: 'new-password-2026' }, 'd');
  assert.equal(fresh.principal.id, user.id);
  assert.equal(JSON.stringify(store.state).includes('new-password-2026'), false);
  assert.equal(JSON.stringify(store.state).includes(input.password), false);
});

test('rename only preserves password and password only preserves username', async () => {
  const { service } = fixture();
  const user = await service.createUser(input, root);
  await service.updateAccount({ username: 'alexia.new', currentPassword: input.password, newPassword: '' }, user, 'a');
  const renamed = await service.login({ username: 'alexia.new', password: input.password }, 'a');
  await service.updateAccount({ currentPassword: input.password, newPassword: 'other-new-password' }, renamed.principal, 'a');
  assert.equal((await service.login({ username: 'alexia.new', password: 'other-new-password' }, 'a')).principal.id, user.id);
});

test('account changes require individual identity, current password and valid fields', async () => {
  const { service } = fixture();
  const user = await service.createUser(input, root);
  const session = await service.login(input, 'a');
  const change = { username: 'alexia.new', currentPassword: input.password };
  await assert.rejects(service.updateAccount(change, root, 'a'), { status: 403 });
  await assert.rejects(service.updateAccount(change, null, 'a'), { status: 403 });
  for (const body of [null, [], { ...change, username: 'bad name' }, { ...change, newPassword: 'short' }, { ...change, newPassword: null }, { ...change, currentPassword: '' }]) {
    await assert.rejects(service.updateAccount(body, user, 'a'), { status: 400 });
  }
  await assert.rejects(service.updateAccount({ ...change, currentPassword: 'wrong' }, user, 'a'), { status: 401 });
  assert.equal(service.authenticate(session.token).username, 'alexia');
});

test('duplicate login is rejected without overwriting either account or revoking sessions', async () => {
  const { service } = fixture();
  const user = await service.createUser(input, root);
  await service.createUser({ ...input, username: 'other' }, root);
  const session = await service.login(input, 'a');
  await assert.rejects(service.updateAccount({ username: 'Other', currentPassword: input.password }, user, 'a'), { status: 409 });
  assert.equal(service.authenticate(session.token).username, 'alexia');
  assert.equal(service.listUsers(root).length, 2);
});

test('wrong current password is rate limited and a later retry succeeds', async () => {
  const { service, advance } = fixture();
  const user = await service.createUser(input, root);
  const change = { username: 'alexia.new', currentPassword: 'wrong' };
  for (let i = 0; i < 5; i++) await assert.rejects(service.updateAccount(change, user, 'a'), { status: 401 });
  await assert.rejects(service.updateAccount({ ...change, currentPassword: input.password }, user, 'a'), { status: 429 });
  advance(15 * 60 * 1000);
  assert.equal((await service.updateAccount({ ...change, currentPassword: input.password }, user, 'a')).principal.username, 'alexia.new');
});

test('concurrent password updates cannot reuse the old credential after the first change', async () => {
  const { service } = fixture();
  const user = await service.createUser(input, root);
  const results = await Promise.allSettled(['first-password-2026', 'second-password-2026'].map(newPassword => service.updateAccount({ currentPassword: input.password, newPassword }, user, 'a')));
  assert.equal(results.filter(result => result.status === 'fulfilled').length, 1);
  assert.equal(results.find(result => result.status === 'rejected').reason.status, 409);
});

test('failed persistence leaves existing password, login and sessions usable', async () => {
  const { service, store } = fixture();
  const user = await service.createUser(input, root);
  const session = await service.login(input, 'a');
  const update = store.update;
  store.update = function(fn) { fn(this.state); throw Error('Disk unavailable'); };
  await assert.rejects(service.updateAccount({ username: 'alexia.new', currentPassword: input.password, newPassword: 'new-password-2026' }, user, 'a'), /Disk unavailable/);
  store.update = update;
  assert.equal(service.authenticate(session.token).username, 'alexia');
  assert.equal((await service.login(input, 'a')).principal.id, user.id);
});
