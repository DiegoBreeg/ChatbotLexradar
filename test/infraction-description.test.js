import test from 'node:test';
import assert from 'node:assert/strict';
import { formatInfractionCode, expandInfractionDescription, descriptionNeedsReview } from '../src/domain/infraction-description.js';

test('formata apenas codigo completo sem fabricar digitos ou mudar codigos desconhecidos', () => {
  assert.equal(formatInfractionCode('50100'), '501-00');
  assert.equal(formatInfractionCode('501-00'), '501-00');
  assert.equal(formatInfractionCode('501'), '501');
  assert.equal(formatInfractionCode(''), '');
  assert.equal(formatInfractionCode('OUTRO'), 'OUTRO');
});

test('resolve codigos conferidos sem misturar desdobramentos e sinaliza abreviacao desconhecida', () => {
  assert.match(expandInfractionDescription('', '52741'), /arrancada brusca/);
  assert.doesNotMatch(expandInfractionDescription('', '52741'), /derrapagem/);
  assert.match(expandInfractionDescription('', '527-42'), /derrapagem ou frenagem/);
  assert.equal(descriptionNeedsReview('Utiliz veíc', '99900'), true);
  assert.equal(descriptionNeedsReview('Utiliz veíc', '52741'), false);
  assert.equal(expandInfractionDescription('Texto fornecido', '99900'), 'Texto fornecido');
});

test('expande siglas conhecidas sem inventar descricao nem alterar demais termos', () => {
  assert.equal(expandInfractionDescription('Dirigir sem CNH, PPD ou ACC.'),
    'Dirigir sem Carteira Nacional de Habilitação, Permissão para Dirigir ou Autorização para Conduzir Ciclomotor.');
  assert.equal(expandInfractionDescription('Descrição fornecida.'), 'Descrição fornecida.');
  assert.equal(expandInfractionDescription(''), '');
});
