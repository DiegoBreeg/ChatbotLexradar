import { formatInfractionCode, expandInfractionDescription, descriptionNeedsReview } from './infraction-description.js';
const ALIASES = { nome_cliente: 'nome', placa_veiculo: 'placa', numero_ait: 'numero_auto' };
const ALLOWED = new Set(['nome', 'primeiro_nome', 'nome_atendente', 'nome_empresa', 'numero_auto', 'valor_multa', 'classificacao', 'codigo_infracao', 'descricao_infracao', 'numero_processo', 'arquivo_origem', 'placa', 'data_infracao', 'hora_infracao', 'data_publicacao', 'tipo_processo', 'prazo', ...Object.keys(ALIASES)]);
export const TEMPLATE_VARIABLES = [...ALLOWED];

export const INFRACTION_OPENING = 'Olá {{primeiro_nome}}, meu nome é {{nome_atendente}}. Identificamos através do Diário Oficial a multa {{descricao_infracao}}.';

export function templateVariables(template) {
  return [...String(template || '').matchAll(/{{\s*([a-z_]+)\s*}}/gi)].map((match) => match[1].toLowerCase());
}

export function validateTemplate(template) {
  const text = String(template || '').trim();
  if (!text) throw new Error('A mensagem da campanha e obrigatoria.');
  if (text.length > 4096) throw new Error('A mensagem excede 4096 caracteres.');
  if (/[{}]/.test(text.replace(/{{\s*[a-z_]+\s*}}/gi, ''))) throw new Error('Variavel malformada. Use {{nome_da_variavel}}.');
  const unknown = [...new Set(templateVariables(text).filter((name) => !ALLOWED.has(name)))];
  if (unknown.length) throw new Error(`Variaveis desconhecidas: ${unknown.join(', ')}.`);
  return text;
}

export function buildProfileTemplate(profile, senderName, continuation = '') {
  if (profile !== 'infraction_first_contact') throw new Error('Perfil de mensagem desconhecido.');
  const safeSender = String(senderName || '').trim();
  if (safeSender.length < 2 || safeSender.length > 80 || /[{}]/.test(safeSender)) throw new Error('Nome do atendente invalido.');
  const suffix = String(continuation || '').trim();
  return validateTemplate(`${INFRACTION_OPENING}${suffix ? `\n\n${suffix}` : ''}`);
}

export function renderTemplate(template, lead, context = {}) {
  const name = String(lead.name || '').trim();
  const values = {
    nome: name,
    primeiro_nome: name.split(/\s+/)[0] || '',
    nome_atendente: context.senderName || '',
    nome_empresa: context.companyName || '', numero_auto: lead.noticeNumber || '', valor_multa: lead.fineAmount || '',
    classificacao: lead.classification || '',
    codigo_infracao: formatInfractionCode(lead.infractionCode || ''),
    descricao_infracao: expandInfractionDescription(lead.infractionDescription || '', lead.infractionCode),
    numero_processo: lead.processNumber || '',
    arquivo_origem: lead.sourceFile || '',
    placa: lead.plate || '', data_infracao: lead.infractionDate || '', hora_infracao: lead.infractionTime || '',
    data_publicacao: lead.publicationDate || '', tipo_processo: lead.processType || '', prazo: lead.deadline || ''
  };
  for (const [alias, key] of Object.entries(ALIASES)) values[alias] = values[key];
  const validated = validateTemplate(template);
  if (context.strict) {
    if (templateVariables(validated).includes('descricao_infracao') && descriptionNeedsReview(lead.infractionDescription, lead.infractionCode)) throw new Error('A descricao desta infracao contem abreviacoes sem correspondencia validada. Confira a descricao antes de preparar a campanha.');
    const missing = [...new Set(templateVariables(validated).filter(key => !String(values[key] ?? '').trim()))];
    if (missing.length) throw new Error(`Dados ausentes para a mensagem: ${missing.join(', ')}.`);
  }
  const rendered = validated.replace(/{{\s*([a-z_]+)\s*}}/gi, (_all, key) => String(values[key.toLowerCase()] ?? ''));
  if (rendered.length > 4096) throw new Error('A mensagem preenchida excede 4096 caracteres.');
  return rendered;
}
