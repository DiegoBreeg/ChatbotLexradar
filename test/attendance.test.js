import test from 'node:test';
import assert from 'node:assert/strict';
import { AttendanceService } from '../src/services/attendance-service.js';

function fixture(enabled = false) {
  const calls = [];
  const store = { state: { instances: [{ name: 'line', state: 'open' }], suppressedPhones: [] }, save() {} };
  const service = new AttendanceService({ store, attendanceEnabled: enabled, evolution: { async sendText(...args) { calls.push(args); return { key: { id: 'sent-1' } }; }, async sendAudio(...args) { calls.push(args); return { key: { id: 'sent-2' } }; } } });
  const inbound = (id = 'incoming-1', text = 'Olá') => ({ event: 'MESSAGES_UPSERT', instance: 'line', data: { key: { id, remoteJid: '5531999999999@s.whatsapp.net', fromMe: false }, pushName: 'Cliente', message: { conversation: text } } });
  return { service, store, calls, inbound };
}

test('attendance persists inbound deduplicates and marks unread', async () => {
  const { service, inbound } = fixture();
  await service.receive(inbound());
  await service.receive(inbound());
  const [c] = service.list();
  assert.equal(c.unread, 1);
  assert.equal(service.conversation(c.id).messages.length, 1);
  service.markRead(c.id);
  assert.equal(service.list()[0].unread, 0);
});
test('attendance guard blocks real sends independently of config', async () => {
  const { service, inbound, calls } = fixture();
  await service.receive(inbound());
  await assert.rejects(service.send(service.list()[0].id, { text: 'Teste', requestId: 'request-1' }), /desligados/);
  assert.equal(calls.length, 0);
});
test('outbound sends on original line and idempotency prevents duplicate sends', async () => {
  const { service, inbound, calls } = fixture(true);
  await service.receive(inbound());
  const id = service.list()[0].id;
  await Promise.all([service.send(id, { text: 'Resposta', requestId: 'request-1' }), service.send(id, { text: 'Resposta', requestId: 'request-1' })]);
  assert.deepEqual(calls, [['line', '5531999999999', 'Resposta']]);
});
test('automatic replies are opt in cooldown bounded and never respond to own events or opt out', async () => {
  const { service, inbound, calls } = fixture(true);
  service.configure({ autoReplyEnabled: true, autoReplyText: 'Atendimento', cooldownHours: 24 });
  await Promise.all([service.receive(inbound()), service.receive(inbound('incoming-2'))]);
  await service.receive(inbound('incoming-3', 'SAIR'));
  assert.equal(calls.length, 1);
});
test('audio rejects URLs and unsupported media, accepts base64 only', async () => {
  const { service, inbound, calls } = fixture(true);
  await service.receive(inbound());
  const id = service.list()[0].id;
  await assert.rejects(service.send(id, { requestId: 'audio-001', audio: { base64: 'http://127.0.0.1', mimeType: 'audio/ogg' } }), /inválido/);
  await service.send(id, { requestId: 'audio-002', audio: { base64: 'YWJj', mimeType: 'audio/ogg' } });
  assert.equal(calls.length, 1);
});
test('unregistered lines and group messages are ignored', async () => {
  const { service, inbound } = fixture();
  const event = inbound(); event.instance = 'other';
  await service.receive(event);
  const group = inbound(); group.data.key.remoteJid = '123@g.us';
  await service.receive(group);
  assert.equal(service.list().length, 0);
});
test('send reconciles webhook echo and status cannot regress', async () => {
  const { service, inbound, store } = fixture(true);
  await service.receive(inbound());
  const id = service.list()[0].id;
  service.evolution.sendText = async () => {
    const echo = inbound('sent-echo', 'Resposta'); echo.data.key.fromMe = true;
    await service.receive(echo);
    return { key: { id: 'sent-echo' } };
  };
  await service.send(id, { text: 'Resposta', requestId: 'echo-request' });
  assert.equal(service.conversation(id).messages.length, 2);
  await service.receive({ event: 'MESSAGES_UPDATE', instance: 'line', data: { keyId: 'sent-echo', status: 'READ' } });
  await service.receive({ event: 'MESSAGES_UPDATE', instance: 'line', data: { keyId: 'sent-echo', status: 'SERVER_ACK' } });
  assert.equal(service.conversation(id).messages.at(-1).status, 'read');
  store.state.attendance.conversations[0].messages.at(-1).status = 'sending';
  new AttendanceService({ store, evolution: service.evolution });
  assert.equal(service.conversation(id).messages.at(-1).status, 'unknown');
});
test('wrapped audio and trusted lid resolve without guessing', async () => {
  const { service, inbound } = fixture();
  const event = inbound(); event.data.key.remoteJid = '12345@lid';
  await service.receive(event); assert.equal(service.list().length, 0);
  event.data.senderPn = '5531999999999@s.whatsapp.net';
  event.data.message = { ephemeralMessage: { message: { audioMessage: { mimetype: 'audio/ogg' } } } };
  await service.receive(event);
  assert.equal(service.conversation(service.list()[0].id).messages[0].type, 'audio');
});
test('forwarding uses link to configured support without moving conversation', async () => {
  const { service, store, inbound, calls } = fixture(true);
  store.state.instances.push({ name: 'support', role: 'support', phoneNumber: '5531988888888' });
  await service.receive(inbound());
  const id = service.list()[0].id;
  await service.forwarding(id, { targetInstance: 'support', requestId: 'forward-001' });
  assert.match(calls[0][2], /https:\/\/wa.me\/5531988888888/);
  assert.equal(service.conversation(id).instance, 'line');
  assert.equal(service.conversation(id).forwardedTo.instance, 'support');
});
test('conversation claim is exclusive and expires safely', async () => {
  const { service, store, inbound } = fixture(true);
  await service.receive(inbound());
  const id = service.list()[0].id;
  service.claim(id, 'operator-a');
  assert.throws(() => service.claim(id, 'operator-b'), { status: 409 });
  await assert.rejects(service.send(id, { actorId: 'operator-b', text: 'Teste', requestId: 'claim-test-1' }), { status: 409 });
  assert.throws(() => service.release(id, 'operator-b'), { status: 409 });
  store.state.attendance.conversations[0].assignment.expiresAt = '1970-01-01T00:00:00.000Z';
  service.claim(id, 'operator-b');
  await service.send(id, { actorId: 'operator-b', text: 'Teste', requestId: 'claim-test-1' });
  service.release(id, 'operator-b');
  assert.equal(service.conversation(id).assignment, undefined);
});
