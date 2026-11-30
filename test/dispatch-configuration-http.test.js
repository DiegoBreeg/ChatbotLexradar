import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import { JsonStore } from '../src/infra/json-store.js';
import { BotService } from '../src/services/bot-service.js';
import { TeamAccessService } from '../src/services/team-access-service.js';
import { createHandler } from '../src/app.js';

async function fixture(t) {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'dispatch-http-'));
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
  const store = new JsonStore(directory); store.load();
  let time = Date.parse('2030-11-04T12:00:00Z');
  const calls = [];
  const evolution = { configured: () => true, createInstance: async () => ({}), sendText: async (...args) => { calls.push(args); return { key: { id: `synthetic-${calls.length}` } }; } };
  const service = new BotService({ store, evolution, dispatchEnabled: true, clock: () => new Date(time) });
  for (const name of ['fixture0', 'fixture1', 'fixture2']) await service.addInstance(name);
  for (const line of store.state.instances) line.state = 'open';
  service.importLeads(Array.from({ length: 30 }, (_, index) => ({ schemaVersion: 1, dataMode: 'live', sourceId: `synthetic-${index}`, name: `Pessoa ${index}`, phones: [`1199999${1000 + index}`], plate: `ABC1D${20 + index}`, infractionDescription: 'Descrição sintética de infração' })));
  service.setLeadPermission(store.state.leads.map(lead => lead.id), 'approved', 'Somente fixture local');
  const configuration = extra => ({ template: 'Texto antigo {{nome}}', instanceIds: store.state.instances.map(line => line.id), routingMode: 'round_robin', minDelayMs: 1000, maxDelayMs: 1000, ...extra });
  const model = service.saveModel({ name: 'Modelo sintético', type: 'infraction', template: 'Texto antigo {{nome}}' });
  const campaign = service.createCampaign(configuration({ modelId: model.id, modelVersion: model.version, instanceIds: [store.state.instances[0].id] }));
  service.activateCampaign(campaign.id, store.state.leads.map(lead => lead.id));
  for (const [index, job] of store.state.jobs.entries()) {
    if (index < 5) Object.assign(job, { status: 'sent', attempts: 1, sentAt: new Date(time).toISOString(), providerMessageId: `historical-${index}` });
    else if (index < 8) Object.assign(job, { status: 'failed', attempts: 1, error: 'Falha histórica preservada' });
  }
  campaign.nextDispatchAt = new Date(time + 90000).toISOString();
  service.pauseCampaign(campaign.id);
  const saved = service.saveModel({ template: 'Olá {{primeiro_nome}}!\n\nPlaca: {{placa}}. Atendente: {{nome_atendente}}.', expectedVersion: model.version }, model.id);
  const input = configuration({ expectedConfigurationVersion: 1, modelId: saved.id, modelVersion: saved.version, senderName: 'Alexia', minDelayMs: 60000, maxDelayMs: 120000 });
  const team = new TeamAccessService({ store });
  const password = 'synthetic-password-2026';
  for (const role of ['admin', 'operator']) await team.createUser({ username: `fixture.${role}`, name: role, role, password }, { role: 'root' });
  const server = http.createServer(createHandler({ service, team, config: { adminToken: 'private-root-fixture', bridgeToken: 'private-bridge-fixture' } }));
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => server.close());
  const base = `http://127.0.0.1:${server.address().port}`;
  const request = (pathname, { method = 'GET', body, token = '', cookie = '', headers = {} } = {}) => fetch(base + pathname, { method, headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}), ...(cookie ? { cookie } : {}), ...headers }, body: body === undefined ? undefined : JSON.stringify(body) });
  const login = async (role, cookie = false) => {
    const response = await request('/api/team/login', { method: 'POST', body: { username: `fixture.${role}`, password }, headers: cookie ? { origin: base, 'x-panel-session': 'cookie' } : {} });
    assert.equal(response.status, 200);
    return cookie ? { cookie: response.headers.get('set-cookie').split(';')[0] } : { token: (await response.json()).token };
  };
  return { store, service, campaign, saved, input, calls, base, request, login, configuration, advance: milliseconds => { time += milliseconds; } };
}

test('campaign configuration endpoints reject anonymous and operator access without touching the pending queue', async t => {
  const c = await fixture(t);
  const operator = await c.login('operator');
  const before = structuredClone(c.store.state);
  const routes = [
    [`/api/campaigns/${c.campaign.id}`, 'PUT', c.input],
    [`/api/campaigns/${c.campaign.id}/pending/preview`, 'POST', c.input],
    [`/api/campaigns/${c.campaign.id}/pending`, 'PUT', { ...c.input, confirmed: true, reviewToken: 'invalid' }],
    [`/api/campaigns/${c.campaign.id}/activate`, 'POST', { leadIds: [], expectedConfigurationVersion: 1 }],
    [`/api/campaigns/${c.campaign.id}/resume`, 'POST', { expectedConfigurationVersion: 1, acknowledgeFrozenModel: true }]
  ];
  for (const [pathname, method, body] of routes) {
    assert.equal((await c.request(pathname, { method, body })).status, 401, `anonymous ${pathname}`);
    assert.equal((await c.request(pathname, { method, body, ...operator })).status, 403, `operator ${pathname}`);
  }
  assert.deepEqual(c.store.state, before);
  assert.equal(c.calls.length, 0);
});

test('an administrator previews and confirms exactly 22 pending messages through protected cookie routes', async t => {
  const c = await fixture(t), admin = await c.login('admin', true);
  const before = structuredClone(c.store.state), pathname = `/api/campaigns/${c.campaign.id}/pending`;
  const previewResponse = await c.request(pathname + '/preview', { method: 'POST', body: c.input, ...admin, headers: { origin: c.base, 'sec-fetch-site': 'same-origin' } });
  assert.equal(previewResponse.status, 200);
  const preview = await previewResponse.json();
  assert.equal(preview.pendingCount, 22);
  assert.equal(preview.changedMessages, 22);
  assert.deepEqual(preview.historicalCounts, { sent: 5, failed: 3 });
  assert.match(preview.preview.message, /^Olá Pessoa!/);
  assert.match(preview.reviewToken, /^\d{13}\.[a-f0-9]{64}$/);
  assert.deepEqual(c.store.state, before, 'preview is read-only');
  const body = { ...c.input, reviewToken: preview.reviewToken, confirmed: true };
  for (const headers of [{}, { origin: 'https://hostile.example' }, { origin: c.base, 'sec-fetch-site': 'same-site' }]) {
    assert.equal((await c.request(pathname, { method: 'PUT', body, ...admin, headers })).status, 403);
  }
  assert.deepEqual(c.store.state, before, 'CSRF rejection leaves all 30 records unchanged');
  const response = await c.request(pathname, { method: 'PUT', body, ...admin, headers: { origin: c.base } });
  assert.equal(response.status, 200);
  const result = await response.json();
  assert.equal(result.updated, 22);
  assert.equal(result.historicalUntouched, 8);
  assert.equal(result.campaign.status, 'paused');
  assert.equal(result.campaign.configurationVersion, 2);
  assert.equal(result.campaign.instanceIds.length, 3);
  assert.equal(result.campaign.nextDispatchAt, before.campaigns[0].nextDispatchAt);
  assert.deepEqual(c.store.state.jobs.filter(job => job.status !== 'queued'), before.jobs.filter(job => job.status !== 'queued'));
  for (const job of c.store.state.jobs.filter(job => job.status === 'queued')) {
    assert.match(job.message, /Atendente: Alexia/);
    assert.equal(job.configurationVersion, 2);
    assert.equal(job.attempts, 0);
  }
  assert.equal(c.calls.length, 0, 'preview and confirmation never send messages');
  assert.equal((await c.request(pathname, { method: 'PUT', body, ...admin, headers: { origin: c.base } })).status, 409, 'the review cannot be replayed');
});

test('review token rejects missing confirmation, forgery, changed proposal, expiry and queue changes atomically', async t => {
  for (const mode of ['confirmation', 'missing', 'forged', 'proposal', 'expiry', 'queue']) await t.test(mode, async inner => {
    const c = await fixture(inner), admin = await c.login('admin');
    const pathname = `/api/campaigns/${c.campaign.id}/pending`;
    const response = await c.request(pathname + '/preview', { method: 'POST', body: c.input, ...admin });
    assert.equal(response.status, 200);
    const preview = await response.json();
    const body = { ...c.input, reviewToken: preview.reviewToken, confirmed: true };
    if (mode === 'confirmation') body.confirmed = false;
    if (mode === 'missing') delete body.reviewToken;
    if (mode === 'forged') body.reviewToken = preview.reviewToken.slice(0, 14) + '0'.repeat(64);
    if (mode === 'proposal') body.minDelayMs = 65000;
    if (mode === 'expiry') c.advance(300000);
    if (mode === 'queue') c.store.state.jobs[8].message = 'Texto modificado depois da prévia';
    const before = structuredClone(c.store.state);
    const rejected = await c.request(pathname, { method: 'PUT', body, ...admin });
    assert.equal(rejected.status, 409);
    assert.deepEqual(c.store.state, before);
    assert.equal(c.calls.length, 0);
  });
});

test('legacy bearer drafts enforce configuration versions and freeze the exact newly saved model', async t => {
  const c = await fixture(t);
  const root = { token: 'private-root-fixture' };
  const draft = c.service.createCampaign(c.configuration({ modelId: c.saved.id, modelVersion: c.saved.version }));
  const input = { ...c.input, expectedConfigurationVersion: 1 };
  const update = await c.request(`/api/campaigns/${draft.id}`, { method: 'PUT', body: input, ...root });
  assert.equal(update.status, 200);
  assert.equal((await update.json()).configurationVersion, 2);
  const before = structuredClone(c.store.state.jobs), leadIds = [c.store.state.leads[0].id];
  assert.equal((await c.request(`/api/campaigns/${draft.id}/activate`, { method: 'POST', body: { leadIds, expectedConfigurationVersion: 1 }, ...root })).status, 409);
  assert.deepEqual(c.store.state.jobs, before);
  const activate = await c.request(`/api/campaigns/${draft.id}/activate`, { method: 'POST', body: { leadIds, expectedConfigurationVersion: 2 }, ...root });
  assert.equal(activate.status, 200);
  const created = c.store.state.jobs.filter(job => job.campaignId === draft.id);
  assert.equal(created.length, 1);
  assert.equal(created[0].message, c.service.previewMessage(leadIds[0], 'Alexia', '', c.saved.id, c.saved.version).message);
  assert.equal(c.calls.length, 0);
});

test('resume forwards configuration version and requires an explicit acknowledgement for an outdated frozen model', async t => {
  const c = await fixture(t), admin = await c.login('admin');
  const pathname = `/api/campaigns/${c.campaign.id}/resume`, before = structuredClone(c.store.state.jobs);
  for (const body of [ {}, { expectedConfigurationVersion: 1 }, { expectedConfigurationVersion: 1, acknowledgeFrozenModel: 'true' }, { expectedConfigurationVersion: 2, acknowledgeFrozenModel: true } ]) {
    assert.equal((await c.request(pathname, { method: 'POST', body, ...admin })).status, 409);
    assert.equal(c.store.state.campaigns.find(item => item.id === c.campaign.id).status, 'paused');
    assert.deepEqual(c.store.state.jobs, before);
  }
  assert.equal((await c.request(pathname, { method: 'POST', body: { expectedConfigurationVersion: 1, acknowledgeFrozenModel: true }, ...admin })).status, 200);
  assert.equal(c.store.state.campaigns.find(item => item.id === c.campaign.id).status, 'active');
  assert.deepEqual(c.store.state.jobs, before);
  assert.equal(c.calls.length, 0, 'resuming the synthetic campaign itself does not dispatch');
});

test('public gateway templates preserve the API Host, Origin and Cookie used by secure team sessions', () => {
  for (const filename of ['Caddyfile', 'Caddyfile.production-template']) {
    const source = fs.readFileSync(new URL(`../deploy/${filename}`, import.meta.url), 'utf8');
    const block = source.match(/handle @api \{([\s\S]*?)\n    \}/)?.[1];
    assert.ok(block, filename);
    assert.match(block, /header_up X-Connector-Public 1/);
    assert.doesNotMatch(block, /header_up\s+-?(?:Host|Origin|Cookie)\b/i);
  }
});
