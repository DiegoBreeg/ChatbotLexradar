import catalog from './infraction-descriptions.json' with { type: 'json' };

// Only explicitly reviewed code-specific entries may replace shorthand.
export function infractionDescriptionReference(code) {
  const entry = catalog.entries[formatInfractionCode(code)];
  return entry ? { description: entry.description, sourceUrl: catalog.sourceUrl, page: entry.page, reviewedAt: catalog.reviewedAt } : null;
}

export function descriptionNeedsReview(value, code) {
  return !infractionDescriptionReference(code) && /\b(?:veíc|utiliz|demonst|manob|frenag|derrap|desliz|arrast|susp|perm|álc)\b|\b[scp]\//i.test(String(value || ''));
}

// Formatting only: preserve the source meaning and never infer an infraction.
export function formatInfractionCode(value) {
  const code = String(value || '').trim();
  const match = code.match(/^(\d{3})[-\s]?(\d{2})$/);
  return match ? `${match[1]}-${match[2]}` : code;
}

const ABBREVIATIONS = {
  CNH: 'Carteira Nacional de Habilitação',
  PPD: 'Permissão para Dirigir',
  ACC: 'Autorização para Conduzir Ciclomotor',
  CRLV: 'Certificado de Registro e Licenciamento de Veículo',
  CRV: 'Certificado de Registro de Veículo',
  CTB: 'Código de Trânsito Brasileiro'
};

export function expandInfractionDescription(value, code = '') {
  const reference = infractionDescriptionReference(code);
  if (reference) return reference.description;
  return String(value || '').trim().replace(/\b(CNH|PPD|ACC|CRLV|CRV|CTB)\b/g,
    abbreviation => ABBREVIATIONS[abbreviation]);
}
