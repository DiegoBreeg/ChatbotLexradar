import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { AttendanceService } from '../src/services/attendance-service.js';
import { AttendanceMediaStore, decodeAttachment } from '../src/services/attendance-media.js';
import { EvolutionClient } from '../src/integrations/evolution-client.js';

function fixture() {
  const calls = [];
  const store = { state: { instances: [{ id: 'i1', name: 'line', state: 'open', enabled: true }], leads: [{ id: 'l1', name: 'Ana' }], jobs: [], suppressedPhones: [] }, save() {} };
  const evolution = { async sendMedia(...args) { calls.push(args); return { key: { id: 'sent-file' } }; } };
  const service = new AttendanceService({ store, evolution, attendanceEnabled: true });
  const inbound = (id, content, time = 1793790000) => ({ event: 'MESSAGES_UPSERT', instance: 'line', data: { key: { id, remoteJid: '5531999999999@s.whatsapp.net', fromMe: false }, messageTimestamp: time, pushName: 'Ana', message: content } });
  return { store, service, calls, evolution, inbound };
}

test('campaign history creates unanswered conversations without provider echo and preserves original dates', async () => {
  const { store, service, inbound } = fixture();
  store.state.jobs = [{ id: 'job', campaignId: 'campaign', leadId: 'l1', instanceId: 'i1', phone: '5531999999999', providerMessageId: 'provider', status: 'sent', sentAt: '2026-11-04T13:00:00.000Z', message: 'Olá' }];
  service.syncDispatched(); service.syncDispatched();
  assert.equal(service.list({ response: 'unanswered' }).length, 1);
  const id = service.list()[0].id;
  assert.equal(service.conversation(id).messages.length, 1);
  await service.receive(inbound('old', { conversation: 'Antes' }, Date.parse('2026-11-03T13:00:00Z') / 1000));
  assert.equal(service.list({ response: 'unanswered' }).length, 1);
  await service.receive(inbound('response', { conversation: 'Sim' }, Date.parse('2026-11-04T13:01:00Z') / 1000));
  assert.equal(service.list({ response: 'responded' }).length, 1);
  const message = service.conversation(id).messages.find(item => item.externalId === 'response');
  assert.equal(message.originalAt, '2026-11-04T13:01:00.000Z');
  assert.ok(message.ingestedAt);
});

test('incoming image/document messages retain downloadable metadata even without captions', async () => {
  const { service, inbound } = fixture();
  const document = inbound('doc', { documentWithCaptionMessage: { message: { documentMessage: { mimetype: 'application/pdf', fileName: '../../contrato.pdf' } } } });
  await service.receive(document); await service.receive(document);
  await service.receive(inbound('image', { imageMessage: { mimetype: 'image/png' } }));
  const messages = service.conversation(service.list()[0].id).messages;
  assert.equal(messages.length, 2);
  assert.equal(messages[0].type, 'document');
  assert.equal(messages[0].fileName, 'contrato.pdf');
  assert.equal(messages[1].type, 'image');
  assert.equal(messages[1].mediaKey.id, 'image');
});

test('outgoing document uses original line, canonical bounded base64 and an idempotent request', async () => {
  const { service, calls, inbound } = fixture();
  await service.receive(inbound('first', { conversation: 'Olá' }));
  const id = service.list()[0].id;
  const attachment = { fileName: 'exemplo.pdf', mimeType: 'application/pdf', base64: Buffer.from('%PDF-1.7\nExample').toString('base64') };
  const body = { attachment, text: 'Documento', requestId: 'file-request-0001' };
  const [a,b] = await Promise.all([service.send(id, body), service.send(id, body)]);
  assert.equal(calls.length, 1);
  assert.equal(calls[0][0], 'line');
  assert.equal(a.id, b.id);
  assert.equal(a.type, 'document');
  assert.equal(a.fileName, 'exemplo.pdf');
  assert.throws(() => decodeAttachment({ ...attachment, base64: 'aHR0cHM6Ly9ldmlsLmV4YW1wbGU=' }), /conteúdo/);
  assert.throws(() => decodeAttachment({ ...attachment, mimeType: 'text/html' }), /formato/);
  assert.throws(() => decodeAttachment({ ...attachment, base64: Buffer.alloc(10 * 1024 * 1024 + 1).toString('base64') }), /10 MB/);
});

test('file cache supports office MIME headers and survives restart without refetching', async t => {
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'expansion-media-'));
  t.after(() => fs.rm(dir, { recursive: true, force: true }));
  const conversation = { id: 'c', instance: 'line' }; const message = { id: 'm', type: 'document', mediaKey: { id: 'source' } };
  let fetches = 0;
  const media = { mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', base64: Buffer.from('PK\x03\x04example').toString('base64') };
  const evolution = { async getAudio() { fetches++; return media; } };
  const cache = new AttendanceMediaStore({ dataDir: dir, evolution });
  assert.equal((await cache.get(conversation, message)).mimeType, media.mimeType);
  const restarted = new AttendanceMediaStore({ dataDir: dir, evolution });
  assert.equal((await restarted.get(conversation, message)).bytes.toString(), 'PK\x03\x04example');
  assert.equal(fetches, 1);
});

test('file persistence failure prevents provider send; concurrent state replacement preserves confirmation', async () => {
  const { store, service, calls, evolution, inbound } = fixture();
  await service.receive(inbound('first', { conversation: 'Olá' }));
  const id = service.list()[0].id;
  const attachment = { fileName: 'exemplo.pdf', mimeType: 'application/pdf', base64: Buffer.from('%PDF-1.7\nExample').toString('base64') };
  store.save = () => { throw Object.assign(new Error('disk'), { code: 'ENOSPC' }); };
  await assert.rejects(service.send(id, { attachment, requestId: 'disk-test-0001' }));
  assert.equal(calls.length, 0);
  assert.equal(service.conversation(id).messages.length, 1);
  store.save = () => {};
  evolution.sendMedia = async () => { store.state = structuredClone(store.state); return { key: { id: 'provider-file' } }; };
  await service.send(id, { attachment, requestId: 'disk-test-0002' });
  const message = service.conversation(id).messages.at(-1);
  assert.equal(message.status, 'sent');
  assert.equal(message.externalId, 'provider-file');
});

test('Evolution media request follows version 2.3.7 contract without sending a real message', async () => {
  let request;
  const client = new EvolutionClient({ baseUrl: 'https://stub.example', apiKey: 'synthetic', fetchImpl: async (url, options) => { request = { url, body: JSON.parse(options.body) }; return new Response('{}', { status: 200 }); } });
  await client.sendMedia('line/a', '5531999999999', { fileName: 'doc.pdf', mimeType: 'application/pdf', base64: 'JVBERi0=' }, 'Legenda');
  assert.equal(request.url, 'https://stub.example/message/sendMedia/line%2Fa');
  assert.deepEqual(request.body, { number: '5531999999999', mediatype: 'document', mimetype: 'application/pdf', fileName: 'doc.pdf', media: 'JVBERi0=', caption: 'Legenda' });
});
