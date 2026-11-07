import test from 'node:test';
import assert from 'node:assert/strict';
import { AttendanceService } from '../src/services/attendance-service.js';
import { tombstoneKeys } from '../src/services/retention-service.js';

const base = Date.parse('2026-11-04T12:00:00Z');
const message = i => ({ id: `m-${String(i).padStart(4, '0')}`, direction: i % 2 ? 'outbound' : 'inbound', originalAt: new Date(base + Math.floor(i / 10) * 1000).toISOString(), text: `Mensagem ${i}`, status: i % 2 ? 'sent' : 'received' });

function fixture(messageCount = 1000) {
  const state = { revision: 0, instances: [{ id: 'i1', name: 'chip1' }, { id: 'i2', name: 'chip2' }], jobs: [], leads: [], attendance: { settings: {}, conversations: [{ id: 'c1', instance: 'chip1', phone: '5511999990001', name: 'Contato', unread: 4, updatedAt: '2026-11-04T12:05:00Z', messages: Array.from({ length: messageCount }, (_, i) => message(i)) }] } };
  const store = { state, save() { this.state.revision++; } };
  const service = new AttendanceService({ store, evolution: {} });
  return { state, store, service };
}

test('mil mensagens com datas iguais percorrem cursores sem perdas nem duplicações', () => {
  const { service } = fixture();
  const expected = service.conversation('c1').messages.map(item => item.id);
  const collected = [];
  let before;
  do {
    const page = service.conversationPage('c1', { limit: 73, ...(before ? { before } : {}) });
    assert.ok(page.messages.length <= 73);
    assert.equal(page.messagePagination.total, 1000);
    assert.equal(page.messagePagination.pageSize, 73);
    collected.unshift(...page.messages.map(item => item.id));
    before = page.messagePagination.nextBefore;
    if (page.messagePagination.hasMore) assert.equal(before, page.messages[0].id);
    else assert.equal(before, '');
  } while (before);
  assert.equal(new Set(collected).size, 1000);
  assert.deepEqual(collected, expected);
  assert.deepEqual(service.conversationPage('c1', { before: expected[0] }).messages, []);
});

test('novas mensagens não deslocam o cursor das páginas anteriores e aparecem na janela mais recente', () => {
  const { state, service } = fixture();
  const latest = service.conversationPage('c1', { limit: 100 });
  const before = latest.messagePagination.nextBefore;
  state.attendance.conversations[0].messages.push({ ...message(1000), id: 'new-event' });
  const older = service.conversationPage('c1', { limit: 100, before });
  assert.deepEqual(older.messages.map(item => item.id), Array.from({ length: 100 }, (_, i) => message(800 + i).id));
  assert.equal(older.messages.some(item => latest.messages.some(other => other.id === item.id)), false);
  assert.equal(service.conversationPage('c1', { limit: 100 }).messages.at(-1).id, 'new-event');
});

test('lista mostra horário original da última mensagem em vez da ingestão de um evento atrasado', async () => {
  const { state, service } = fixture(0);
  const receive = (id, originalAt) => service.receive({ event: 'messages.upsert', instance: 'chip1', data: { key: { id, remoteJid: '5511999990001@s.whatsapp.net', fromMe: false }, messageTimestamp: Date.parse(originalAt) / 1000, message: { conversation: id } } });
  const originalAt = '2020-01-02T14:32:00.000Z';
  await receive('evento-recebido-com-atraso', originalAt);
  const first = service.listPage().items[0];
  assert.equal(first.lastMessageAt, originalAt);
  assert.ok(Date.parse(first.updatedAt) > Date.parse(originalAt), 'a data de atualização continua registrando a ingestão atual');

  await receive('evento-ainda-mais-antigo', '2020-01-01T09:00:00.000Z');
  const summary = service.listPage().items[0];
  assert.equal(summary.lastMessageAt, originalAt);
  assert.equal(summary.lastMessage, 'evento-recebido-com-atraso', 'evento atrasado não substitui a última mensagem cronológica');
  assert.equal(service.list()[0].lastMessageAt, originalAt);
  assert.equal(summary.updatedAt, state.attendance.conversations[0].updatedAt);
  assert.equal(service.conversationPage('c1').messages.at(-1).originalAt, summary.lastMessageAt);
});

test('cursor removido retorna conflito e páginas são cópias isoladas em ordem cronológica', () => {
  const { state, service } = fixture();
  const latest = service.conversationPage('c1');
  const before = latest.messagePagination.nextBefore;
  latest.messages[0].text = 'Não deve alterar a base';
  assert.notEqual(state.attendance.conversations[0].messages[950].text, latest.messages[0].text);
  state.attendance.conversations[0].messages = state.attendance.conversations[0].messages.filter(item => item.id !== before);
  assert.throws(() => service.conversationPage('c1', { before }), error => error.status === 409);
  state.attendance.conversations[0].messages = [message(2), message(1), { ...message(0), originalAt: '2026-11-04T11:00:00Z' }];
  assert.deepEqual(service.conversationPage('c1').messages.map(item => item.id), ['m-0000', 'm-0002', 'm-0001']);
});

test('histórico paginado e POSTs opcionais não clonam conteúdo fora da fatia solicitada', () => {
  const { state, service } = fixture();
  Object.defineProperty(state.attendance.conversations[0].messages[0], 'text', { enumerable: true, get() { throw new Error('Mensagem fora da página foi clonada'); } });
  assert.equal(service.conversationPage('c1').messages.length, 50);
  const read = service.markRead('c1', { limit: 10 });
  assert.equal(read.messages.length, 10); assert.equal(read.unread, 0);
  const claimed = service.claim('c1', 'operator', { limit: 10 });
  assert.equal(claimed.messages.length, 10); assert.equal(claimed.assignment.actorId, 'operator');
  const released = service.release('c1', 'operator', { limit: 10 });
  assert.equal(released.messages.length, 10); assert.equal(released.assignment, undefined);
});

test('detalhe sem remessa mantém a resposta antiga fora das últimas cinquenta mensagens e dos POSTs paginados', () => {
  const { state, service } = fixture();
  const conversation = state.attendance.conversations[0];
  for (const item of conversation.messages) item.direction = 'outbound';
  conversation.messages[0].direction = 'inbound';
  Object.defineProperty(conversation.messages[0], 'text', { enumerable: true, get() { throw new Error('Resposta antiga fora da página foi clonada'); } });
  conversation.responded = false;
  conversation.lastReturn = 'Sem resposta';

  const summary = service.listPage().items[0];
  const page = service.conversationPage('c1');
  assert.equal(page.messages.length, 50);
  assert.equal(page.messages.some(item => item.direction === 'inbound'), false);
  assert.equal(page.responded, true);
  assert.equal(page.lastReturn, 'Respondeu');
  assert.equal(page.responded, summary.responded);
  assert.equal(page.lastReturn, summary.lastReturn);
  const payloadWithoutRemittanceContext = { ...page, leadContext: null };
  assert.equal(Boolean(payloadWithoutRemittanceContext.leadContext?.responded || payloadWithoutRemittanceContext.responded), true);

  for (const result of [service.markRead('c1', { limit: 10 }), service.claim('c1', 'operator', { limit: 10 }), service.release('c1', 'operator', { limit: 10 })]) {
    assert.equal(result.messages.length, 10);
    assert.equal(result.responded, true);
    assert.equal(result.lastReturn, 'Respondeu');
  }
  const beforeFirst = service.conversationPage('c1', { before: conversation.messages[0].id });
  assert.deepEqual(beforeFirst.messages, []);
  assert.equal(beforeFirst.responded, true, 'a janela vazia não apaga o estado da conversa inteira');
});

test('recibo preservado conta no detalhe mas não responde a um novo disparo confirmado após a limpeza', () => {
  const { state, service } = fixture(0);
  const conversation = state.attendance.conversations[0];
  const phone = conversation.phone;
  state.responseReceipts = [
    { id: 'retained', instance: 'chip1', phone, originalAt: '2026-11-04T12:00:00Z' },
    { id: 'other-line', instance: 'chip2', phone, originalAt: '2026-11-04T12:10:00Z' },
    { id: 'other-phone', instance: 'chip1', phone: '5511999990002', originalAt: '2026-11-04T12:10:00Z' }
  ];
  const check = expected => {
    const results = [service.listPage().items[0], service.conversationPage('c1'), service.markRead('c1', { limit: 10 }), service.claim('c1', 'operator', { limit: 10 }), service.release('c1', 'operator', { limit: 10 })];
    for (const result of results) {
      assert.equal(result.responded, expected);
      assert.equal(result.lastReturn, expected ? 'Respondeu' : 'Sem resposta');
    }
  };
  check(true);
  state.jobs = [
    { id: 'new-dispatch', instanceId: 'i1', phone, status: 'sent', sentAt: '2026-11-04T12:05:00Z' },
    { id: 'other-line-dispatch', instanceId: 'i2', phone, status: 'sent', sentAt: '2026-11-04T12:30:00Z' },
    { id: 'other-phone-dispatch', instanceId: 'i1', phone: '5511999990002', status: 'sent', sentAt: '2026-11-04T12:30:00Z' },
    { id: 'not-confirmed', instanceId: 'i1', phone, status: 'unknown', sentAt: '2026-11-04T12:30:00Z' }
  ];
  assert.deepEqual(conversation.messages, [], 'o job confirmado continua sendo a barreira mesmo sem histórico local');
  check(false);
  conversation.messages.push({ id: 'fresh-response', direction: 'inbound', originalAt: '2026-11-04T12:06:00Z', text: 'Resposta ao disparo novo', status: 'received' });
  check(true);
});

test('mil conversas filtram e ordenam antes de resumir somente a página necessária', () => {
  const { state, service } = fixture(0);
  let summarized = 0;
  state.attendance.conversations = Array.from({ length: 1000 }, (_, i) => ({ id: `c-${i}`, instance: i % 2 ? 'chip2' : 'chip1', phone: `55119999${String(10000 + i)}`, name: `Contato ${i}`, unread: 0, updatedAt: new Date(base + i * 1000).toISOString(), messages: [{ id: `last-${i}`, direction: i % 2 ? 'outbound' : 'inbound', at: new Date(base).toISOString(), get text() { summarized++; return `Última ${i}`; } }] }));
  const first = service.listPage();
  assert.deepEqual(first.pagination, { page: 1, pageSize: 50, total: 1000, totalPages: 20 });
  assert.equal(first.items[0].id, 'c-999'); assert.equal(first.items.at(-1).id, 'c-950');
  assert.equal(summarized, 50, 'nenhuma prévia de conversa fora da página foi renderizada');
  summarized = 0;
  const filtered = service.listPage({ instance: 'chip1', response: 'responded', page: 2, pageSize: 25 });
  assert.equal(filtered.pagination.total, 500); assert.equal(filtered.items.length, 25); assert.equal(filtered.items[0].id, 'c-948');
  assert.equal(summarized, 25);
  const searched = service.listPage({ instance: 'chip1', search: 'Contato 99' });
  assert.deepEqual(searched.items.map(item => item.id), ['c-998', 'c-996', 'c-994', 'c-992', 'c-990']);
});

test('busca por placa/processo e filtro de respostas preservam os recibos após limpeza', () => {
  const { state, service } = fixture(0);
  state.leads = [{ id: 'l1', phones: ['5511999990001'], name: 'Nome da origem', plate: 'ABC1D23', processNumber: 'PROCESSO-123' }];
  state.responseReceipts = [{ id: 'receipt', instance: 'chip1', phone: '5511999990001', originalAt: '2026-11-04T12:00:00Z' }];
  assert.equal(service.listPage({ search: 'ABC1D23', response: 'responded' }).pagination.total, 1);
  assert.equal(service.listPage({ search: 'processo-123', response: 'unanswered' }).pagination.total, 0);
});

test('métodos legados continuam retornando toda a lista e o histórico sem alterar o contrato', () => {
  const { service } = fixture();
  assert.ok(Array.isArray(service.list()));
  assert.equal(service.conversation('c1').messages.length, 1000);
  assert.equal(service.markRead('c1').messages.length, 1000);
  assert.equal(service.claim('c1', 'operator').messages.length, 1000);
  assert.equal(service.release('c1', 'operator').messages.length, 1000);
  assert.equal(service.conversation('c1').messagePagination, undefined);
});

test('queries inválidas não alteram leitura/atribuição e cursor de outra conversa não é aceito', () => {
  const { state, service } = fixture();
  const original = structuredClone(state);
  for (const query of [{ limit: 0 }, { limit: 201 }, { limit: [] }, { limit: true }, { limit: '1e2' }, { before: {} }, { before: ' x ' }, { before: '\n' }, { before: 'x'.repeat(201) }]) assert.throws(() => service.conversationPage('c1', query), error => error.status === 400);
  for (const query of [{ page: 0 }, { pageSize: 201 }, { page: [] }, { pageSize: '1e2' }, { search: [] }, { instance: [] }, { response: 'none' }]) assert.throws(() => service.listPage(query), error => error.status === 400);
  assert.throws(() => service.markRead('c1', { limit: 201 }), error => error.status === 400);
  assert.throws(() => service.claim('c1', 'operator', { before: 'removed-cursor' }), error => error.status === 409);
  assert.throws(() => service.release('c1', 'operator', { before: 'removed-cursor' }), error => error.status === 409);
  assert.deepEqual(state, original, 'falha de paginação não grava leitura nem reserva');
  assert.throws(() => service.conversationPage('absent'), error => error.status === 404);
  state.attendance.conversations.push({ id: 'c2', instance: 'chip2', phone: '5511999990002', messages: [{ id: 'other-cursor', at: '2026-11-04T10:00:00Z' }] });
  assert.throws(() => service.conversationPage('c1', { before: 'other-cursor' }), error => error.status === 409);
});

test('referência de mídia clona somente a mensagem solicitada e usa metadados mínimos da conversa', () => {
  const { state, service } = fixture();
  Object.defineProperty(state.attendance.conversations[0].messages[0], 'text', { enumerable: true, get() { throw new Error('Histórico inteiro foi clonado'); } });
  const target = state.attendance.conversations[0].messages[975];
  target.type = 'audio'; target.mediaKey = { id: 'provider-audio' };
  const reference = service.mediaReference('c1', target.id);
  assert.deepEqual(reference.conversation, { id: 'c1', instance: 'chip1', phone: '5511999990001' });
  assert.equal(reference.message.id, target.id);
  reference.message.mediaKey.id = 'Não deve alterar a base';
  assert.equal(target.mediaKey.id, 'provider-audio');
  assert.throws(() => service.mediaReference('c1', 'missing'), error => error.status === 404);
  assert.throws(() => service.mediaReference('missing', target.id), error => error.status === 404);
});

test('abrir conversa existente aceita histórico limitado e criar valida query antes de alterar estado', () => {
  const { state, service } = fixture();
  state.instances[0].role = 'attendance';
  const input = { instance: 'chip1', phone: '11999990001' };
  assert.equal(service.startConversation(input).messages.length, 1000, 'chamada legada permanece completa');
  Object.defineProperty(state.attendance.conversations[0].messages[0], 'text', { enumerable: true, get() { throw new Error('Conversa existente não deveria clonar todo o histórico'); } });
  assert.equal(service.startConversation(input, { limit: 10 }).messages.length, 10);
  const count = state.attendance.conversations.length;
  const revision = state.revision;
  for (const query of [{ limit: 201 }, { limit: [] }, null]) assert.throws(() => service.startConversation({ instance: 'chip1', phone: '11999990003' }, query), error => error.status === 400);
  assert.throws(() => service.startConversation({ instance: 'chip1', phone: '11999990003' }, { before: 'nonexistent' }), error => error.status === 409);
  assert.equal(state.attendance.conversations.length, count);
  assert.equal(state.revision, revision);
  const created = service.startConversation({ instance: 'chip1', phone: '11999990003' }, { limit: 10 });
  assert.deepEqual(created.messages, []);
  assert.deepEqual(created.messagePagination, { pageSize: 10, total: 0, hasMore: false, nextBefore: '' });
});

test('sincronização de mil jobs usa identidades indexadas e repetir não duplica nem salva novamente', () => {
  const { state, store, service } = fixture(0);
  state.instances = Array.from({ length: 20 }, (_, i) => ({ id: `line-${i}`, name: `chip-${i}` }));
  state.attendance.conversations = [];
  let identityReads = 0;
  state.leads = Array.from({ length: 1000 }, (_, i) => ({ get id() { identityReads++; return `lead-${i}`; }, name: `Contato ${i}` }));
  state.jobs = Array.from({ length: 1000 }, (_, i) => ({ id: `job-${i}`, leadId: `lead-${i}`, campaignId: 'r1', instanceId: `line-${i % 20}`, phone: `55119999${String(10000 + i)}`, providerMessageId: `provider-${i}`, status: 'sent', sentAt: new Date(base + i * 1000).toISOString(), message: `Texto ${i}` }));
  const revision = state.revision;
  service.syncDispatched();
  assert.equal(state.attendance.conversations.length, 1000);
  assert.equal(state.attendance.conversations.flatMap(c => c.messages).length, 1000);
  assert.equal(new Set(state.attendance.conversations.flatMap(c => c.messages.map(m => m.jobId))).size, 1000);
  assert.ok(identityReads <= 2000, 'consulta de mil leads não deve percorrer a coleção inteira para cada job');
  assert.equal(store.state.revision, revision + 1);
  service.syncDispatched();
  assert.equal(state.attendance.conversations.length, 1000);
  assert.equal(state.attendance.conversations.flatMap(c => c.messages).length, 1000);
  assert.equal(store.state.revision, revision + 1, 'sincronização sem alterações não grava estado');
  assert.ok(identityReads <= 4000);
});

test('sincronização preserva eco lido e tombstones sem recriar mensagens removidas', () => {
  const { state, service } = fixture(0);
  const phone = state.attendance.conversations[0].phone;
  state.attendance.conversations[0].messages.push({ id: 'echo', externalId: 'provider-1', direction: 'outbound', type: 'text', text: 'Texto original', at: new Date(base).toISOString(), status: 'read' });
  state.jobs = [
    { id: 'job-1', campaignId: 'r1', instanceId: 'i1', phone, providerMessageId: 'provider-1', status: 'sent', sentAt: new Date(base).toISOString(), message: 'Texto original' },
    { id: 'job-2', campaignId: 'r1', instanceId: 'i1', phone, providerMessageId: 'provider-2', status: 'sent', sentAt: new Date(base).toISOString(), message: 'Texto apagado' },
    { id: 'job-3', campaignId: 'r1', instanceId: 'i1', phone, providerMessageId: 'provider-3', status: 'queued', message: 'Não enviado' }
  ];
  state.messageTombstones = tombstoneKeys('chip1', phone, { jobId: 'job-2', externalId: 'provider-2' }).map(id => ({ id }));
  service.syncDispatched(); service.syncDispatched();
  const messages = state.attendance.conversations[0].messages;
  assert.equal(messages.length, 1);
  assert.equal(messages[0].id, 'echo'); assert.equal(messages[0].jobId, 'job-1');
  assert.equal(messages[0].remittanceId, 'r1'); assert.equal(messages[0].status, 'read');
});

test('mil disparos da mesma conversa mantêm sequência cronológica e identificação única', () => {
  const { state, service } = fixture(0);
  const phone = state.attendance.conversations[0].phone;
  state.jobs = Array.from({ length: 1000 }, (_, i) => ({ id: `job-${i}`, campaignId: `r-${i}`, instanceId: 'i1', phone, providerMessageId: `provider-${i}`, status: 'sent', sentAt: new Date(base + (1000 - i) * 1000).toISOString(), message: `Texto ${i}` }));
  service.syncDispatched(); service.syncDispatched();
  const messages = state.attendance.conversations[0].messages;
  assert.equal(messages.length, 1000);
  assert.equal(messages[0].jobId, 'job-999'); assert.equal(messages.at(-1).jobId, 'job-0');
  assert.equal(new Set(messages.map(m => m.externalId)).size, 1000);
});
