import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { createHandler } from '../src/app.js';
import { TeamAccessService } from '../src/services/team-access-service.js';

const credentials = { username: 'equipe', name: 'Equipe', password: 'synthetic-team-password-2026', role: 'admin' };
async function fixture(t, { publicIngress = false } = {}) {
  let now = Date.now();
  const store = { state: {}, update(fn) { fn(this.state); } };
  const team = new TeamAccessService({ store, now: () => now });
  await team.createUser(credentials, { role: 'root' });
  let writes = 0;
  const service = { status: () => ({ ok: true }), configureSettings: () => { writes++; return { ok: true }; } };
  const config = { adminToken: 'private-root-secret', bridgeToken: 'private-bridge-secret' };
  const server = http.createServer(createHandler({ service, config, team }));
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => server.close());
  const base = `http://127.0.0.1:${server.address().port}`;
  const origin = publicIngress ? base.replace('http:', 'https:') : base;
  const ingress = publicIngress ? { 'x-connector-public': '1' } : {};
  const request = (path, { method = 'GET', headers = {}, body } = {}) => fetch(base + path, {
    method, headers: { ...ingress, ...headers }, body: body === undefined ? undefined : JSON.stringify(body)
  });
  const login = async () => {
    const response = await request('/api/team/login', { method: 'POST', headers: { origin, 'x-panel-session': 'cookie', 'content-type': 'application/json', 'sec-fetch-site': 'same-origin' }, body: credentials });
    assert.equal(response.status, 200);
    return { cookie: response.headers.get('set-cookie').split(';')[0], cookieHeader: response.headers.get('set-cookie'), data: await response.json() };
  };
  return { store, team, request, origin, login, advance: ms => { now += ms; }, writes: () => writes };
}

test('public panel cookie survives reload and service restart without exposing the bearer token', async t => {
  const c = await fixture(t, { publicIngress: true });
  const login = await c.login();
  assert.equal(login.data.cookieSession, true);
  assert.equal(login.data.token, undefined);
  assert.match(login.cookieHeader, /; HttpOnly; SameSite=Strict; Secure; Max-Age=\d+; Expires=/);
  assert.match(login.cookieHeader, /; Path=\/api\//);
  assert.doesNotMatch(login.cookieHeader, /Domain=/i);
  assert.ok(c.store.state.teamSessions[0].tokenHash);
  assert.equal(JSON.stringify(c.store.state).includes(login.cookie.split('=')[1]), false);
  for (let i = 0; i < 2; i++) {
    const restored = await c.request('/api/team/session', { headers: { cookie: login.cookie } });
    assert.equal(restored.status, 200);
    assert.deepEqual(await restored.json(), login.data);
    assert.equal((await c.request('/api/status', { headers: { cookie: login.cookie } })).status, 200);
  }
  const restarted = new TeamAccessService({ store: c.store });
  assert.equal(restarted.session(login.cookie.split('=')[1]).principal.username, 'equipe');
});

test('cookie authentication requires exact origin for writes and rejects cross-site reads or login', async t => {
  const c = await fixture(t, { publicIngress: true });
  const login = await c.login();
  for (const headers of [
    {}, { origin: 'https://hostile.example' }, { origin: 'https://equipe.example:8443' },
    { origin: c.origin, 'sec-fetch-site': 'same-site' }, { origin: c.origin, 'sec-fetch-site': 'cross-site' }
  ]) {
    const denied = await c.request('/api/settings', { method: 'PUT', headers: { cookie: login.cookie, 'content-type': 'application/json', ...headers }, body: {} });
    assert.equal(denied.status, 403);
  }
  assert.equal(c.writes(), 0);
  const allowed = await c.request('/api/settings', { method: 'PUT', headers: { cookie: login.cookie, origin: c.origin, 'sec-fetch-site': 'same-origin', 'content-type': 'application/json' }, body: {} });
  assert.equal(allowed.status, 200);
  assert.equal(c.writes(), 1);
  assert.equal((await c.request('/api/team/session', { headers: { cookie: login.cookie, 'sec-fetch-site': 'cross-site' } })).status, 403);
  assert.equal((await c.request('/api/team/login', { method: 'POST', headers: { 'x-panel-session': 'cookie', origin: 'https://hostile.example', 'content-type': 'application/json' }, body: credentials })).status, 403);
});

test('logout and expiry revoke a restored cookie and clear it from the browser', async t => {
  const c = await fixture(t);
  const login = await c.login();
  const logout = await c.request('/api/team/logout', { method: 'POST', headers: { cookie: login.cookie, origin: c.origin } });
  assert.equal(logout.status, 200);
  assert.match(logout.headers.get('set-cookie'), /Max-Age=0/);
  assert.equal((await c.request('/api/team/session', { headers: { cookie: login.cookie } })).status, 401);
  const next = await c.login();
  c.advance(8 * 60 * 60 * 1000);
  const expired = await c.request('/api/team/session', { headers: { cookie: next.cookie } });
  assert.equal(expired.status, 401);
  assert.match(expired.headers.get('set-cookie'), /Max-Age=0/);
  assert.equal((await c.request('/api/status', { headers: { cookie: next.cookie } })).status, 401);
});

test('changing credentials clears the cookie and revokes all previous sessions', async t => {
  const c = await fixture(t);
  const first = await c.login();
  const second = await c.login();
  const response = await c.request('/api/team/account', { method: 'PUT', headers: { cookie: first.cookie, origin: c.origin, 'content-type': 'application/json' }, body: { username: 'equipe.nova', currentPassword: credentials.password } });
  assert.equal(response.status, 200);
  assert.match(response.headers.get('set-cookie'), /Max-Age=0/);
  for (const cookie of [first.cookie, second.cookie]) assert.equal((await c.request('/api/team/session', { headers: { cookie } })).status, 401);
});

test('bearer clients remain compatible and malformed or duplicate cookies never authenticate', async t => {
  const c = await fixture(t);
  const response = await c.request('/api/team/login', { method: 'POST', headers: { 'content-type': 'application/json' }, body: credentials });
  const { token } = await response.json();
  assert.ok(token);
  assert.equal(response.headers.get('set-cookie'), null);
  assert.equal((await c.request('/api/status', { headers: { authorization: `Bearer ${token}` } })).status, 200);
  assert.equal((await c.request('/api/settings', { method: 'PUT', headers: { authorization: 'Bearer private-root-secret', 'content-type': 'application/json' }, body: {} })).status, 200);
  const login = await c.login();
  for (const cookie of ['lexradar_team_session=garbage', `${login.cookie}; ${login.cookie}`]) assert.equal((await c.request('/api/team/session', { headers: { cookie } })).status, 401);
  assert.equal((await c.request('/api/status', { headers: { cookie: login.cookie, authorization: 'Bearer invalid-explicit-token' } })).status, 401);
  assert.equal((await c.request('/api/v1/leads/import', { method: 'POST', headers: { cookie: login.cookie, 'content-type': 'application/json' }, body: { leads: [] } })).status, 401);
});
