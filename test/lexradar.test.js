import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { discoverLexRadarStatePath, extractEligibleLeads, readLexRadarState } from '../src/integrations/lexradar.js';

test('descobre a base pelo marcador oficial do LexRadar em outro computador', () => {
  const appData = 'C:\\Users\\Cliente\\AppData\\Roaming';
  const marker = path.win32.join(appData, 'lexradar', 'data-root-location.json');
  const fsApi = {
    existsSync: (target) => target === marker,
    readFileSync: (target) => {
      assert.equal(target, marker);
      return JSON.stringify({ version: 1, dataRoot: 'E:\\LexRadar-Dados' });
    }
  };
  assert.equal(discoverLexRadarStatePath({ platform: 'win32', appData, homeDir: 'C:\\Users\\Cliente', fsApi, pathApi: path.win32 }), 'E:\\LexRadar-Dados\\data\\lexradar-data.json');
});

test('usa caminho explicito quando configurado e fallback de Documentos sem marcador', () => {
  assert.equal(discoverLexRadarStatePath({ explicitPath: 'F:\\Base\\estado.json', platform: 'win32', pathApi: path.win32 }), 'F:\\Base\\estado.json');
  const expected = 'C:\\Users\\Cliente\\Documents\\LexRadar-Dados\\data\\lexradar-data.json';
  const fsApi = { existsSync: (target) => target === expected };
  assert.equal(discoverLexRadarStatePath({ platform: 'win32', appData: '', homeDir: 'C:\\Users\\Cliente', fsApi, pathApi: path.win32 }), expected);
});

test('falha visivelmente quando o marcador do LexRadar esta invalido', () => {
  const appData = 'C:\\Users\\Cliente\\AppData\\Roaming';
  const marker = path.win32.join(appData, 'lexradar', 'data-root-location.json');
  const fsApi = { existsSync: (target) => target === marker, readFileSync: () => '{' };
  assert.throws(() => discoverLexRadarStatePath({ platform: 'win32', appData, fsApi, pathApi: path.win32 }), /local de dados/);
});

test('extrai somente resultado live finalizado com telefone', () => {
  const state = { settings: { mode: 'live' }, records: [
    { id: 'ok', batchId: 'b1', status: 'Finalizado', type: 'infractions', name: 'Pessoa Teste', phones: ['11999991234'], cpf: 'nao-deve-sair', plate: 'ABC1D23' },
    { id: 'demo', dataMode: 'demo', status: 'Finalizado', phones: ['11999991234'] },
    { id: 'pending', status: 'Aguardando consulta', phones: ['11999991234'] }
  ] };
  const leads = extractEligibleLeads(state);
  assert.equal(leads.length, 1);
  assert.equal(leads[0].sourceId, 'ok');
  assert.equal('cpf' in leads[0], false);
  assert.equal(leads[0].plate, 'ABC1D23');
});

test('aceita status concluido com acento e limita o tamanho de campos', () => {
  const leads = extractEligibleLeads({ settings: { mode: 'live' }, records: [
    { id: '1', status: 'Reutilizado do histórico', phones: ['11999991234'], infractionDescription: 'x'.repeat(3000) }
  ] });
  assert.equal(leads.length, 1);
  assert.equal(leads[0].infractionDescription.length, 2000);
});

test('le a descricao da regra do LexRadar sem substituir descricao explicita', () => {
  const records = [
    { id: 'rule', infractionDescription: ' ', classificationRule: { description: 'Descricao da regra' } },
    { id: 'explicit', infractionDescription: 'Descricao original', classificationRule: { description: 'Outra descricao' } },
    { id: 'missing' }
  ].map(record => ({ ...record, status: 'Finalizado', phones: ['11999991234'] }));
  const leads = extractEligibleLeads({ settings: { mode: 'live' }, records });
  assert.deepEqual(leads.map(lead => lead.infractionDescription), ['Descricao da regra', 'Descricao original', '']);
});

test('bloqueia lote acima do limite configurado', () => {
  const records = [1, 2].map((id) => ({ id: String(id), status: 'Finalizado', phones: ['11999991234'] }));
  assert.throws(() => extractEligibleLeads({ settings: { mode: 'live' }, records }, { maxLeads: 1 }), /limite configurado/);
});

test('sincroniza os campos de mensagens sem enviar documentos pessoais ou dados brutos', () => {
  const record = { id: 'variables', status: 'Finalizado', phones: ['11999991234'],
    plate: 'ABC1D23', infractionDate: '01/10/2026', infractionTime: '10:30',
    publicationDate: '02/10/2026', processType: 'Processo administrativo', deadline: '20/10/2026',
    cpf: 'private', originalData: { private: true } };
  const [lead] = extractEligibleLeads({ settings: { mode: 'live' }, records: [record] });
  for (const field of ['plate', 'infractionDate', 'infractionTime', 'publicationDate', 'processType', 'deadline']) assert.equal(lead[field], record[field]);
  assert.equal('cpf' in lead, false);
  assert.equal('originalData' in lead, false);
});

test('leitura rejeita JSON incompleto e arquivo acima do limite', (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'lexradar-state-'));
  const file = path.join(dir, 'state.json');
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  fs.writeFileSync(file, '{');
  assert.throws(() => readLexRadarState(file), /JSON invalido/);
  fs.writeFileSync(file, JSON.stringify({ settings: {}, records: [] }));
  assert.throws(() => readLexRadarState(file, { maxBytes: 2 }), /excede/);
});
