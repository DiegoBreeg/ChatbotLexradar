import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
const catalog = JSON.parse(fs.readFileSync(new URL('../src/domain/infraction-descriptions.json', import.meta.url), 'utf8'));

test('reviewed descriptions preserve specific subdivision instead of broader statutory alternatives', () => {
  assert.match(catalog.entries['527-41'].description, /arrancada brusca/);
  assert.doesNotMatch(catalog.entries['527-41'].description, /derrapagem|frenagem/);
  assert.match(catalog.entries['527-42'].description, /derrapagem ou frenagem/);
  assert.doesNotMatch(catalog.entries['527-42'].description, /arrancada/);
  assert.doesNotMatch(catalog.entries['516-92'].description, /álcool/);
  assert.doesNotMatch(catalog.entries['703-01'].description, /vestuário/);
  assert.match(catalog.entries['745-50'].description, /até 20%/);
  assert.match(catalog.entries['772-20'].description, /pista simples.*fora dos perímetros urbanos.*desprovidos de luzes de rodagem diurna/);
});

test('every reviewed entry retains source, original text and page for audit', () => {
  assert.equal(Object.keys(catalog.entries).length, 6);
  assert.match(catalog.sourceUrl, /^https:\/\/www\.gov\.br\/transportes\//);
  assert.match(catalog.sourceSha256, /^[a-f0-9]{64}$/);
  for (const [code, entry] of Object.entries(catalog.entries)) {
    assert.match(code, /^\d{3}-\d{2}$/);
    assert.ok(entry.page > 0 && Number.isInteger(entry.page));
    assert.ok(entry.sourceSummary && entry.description && entry.legalBasis);
  }
});
