import { pathToFileURL } from 'node:url';
import { setTimeout as sleep } from 'node:timers/promises';
import { getConfig } from './config.js';
import { iterateEligibleLeads, readLexRadarState } from './integrations/lexradar.js';

const IMPORT_MAX_LEADS = 10000;
const IMPORT_MAX_BYTES = 5 * 1024 * 1024;
const DEFAULT_BATCH_MAX_BYTES = IMPORT_MAX_BYTES - 1024;
const RESPONSE_MAX_BYTES = 64 * 1024;
const PAYLOAD_PREFIX = '{"leads":[';
const PAYLOAD_SUFFIX = ']}';

export function assertSafeDestination(rawUrl, allowRemote = false) {
  let url;
  try { url = new URL(rawUrl); } catch { throw new Error('BOT_REMOTE_URL invalida.'); }
  if (url.username || url.password || url.search || url.hash || url.pathname !== '/') throw new Error('BOT_REMOTE_URL deve ser uma origem sem credenciais, caminho, consulta ou fragmento.');
  const loopback = ['127.0.0.1', 'localhost', '[::1]'].includes(url.hostname);
  if (!allowRemote && (!loopback || url.protocol !== 'http:')) {
    throw new Error('BOT_REMOTE_URL deve apontar para o tunel local HTTP. Use BRIDGE_ALLOW_REMOTE=true somente para um endpoint HTTPS deliberadamente publicado.');
  }
  if (allowRemote && url.protocol !== 'https:' && !(loopback && url.protocol === 'http:')) throw new Error('Endpoint remoto da ponte deve usar HTTPS.');
  return url;
}

export function* createBridgeBatches(leads, { maxLeads = IMPORT_MAX_LEADS, maxBytes = DEFAULT_BATCH_MAX_BYTES, signal } = {}) {
  if (!Number.isInteger(maxLeads) || maxLeads < 1 || maxLeads > IMPORT_MAX_LEADS
    || !Number.isInteger(maxBytes) || maxBytes < 1024 || maxBytes >= IMPORT_MAX_BYTES) {
    throw new Error('Limites de lote da ponte invalidos.');
  }
  const envelopeBytes = Buffer.byteLength(PAYLOAD_PREFIX + PAYLOAD_SUFFIX);
  let records = []; let bytes = envelopeBytes; let emitted = false;
  for (const lead of leads) {
    signal?.throwIfAborted();
    const serialized = JSON.stringify(lead);
    const leadBytes = Buffer.byteLength(serialized);
    if (leadBytes + envelopeBytes > maxBytes) {
      // Do not include record IDs, names, phones or serialized contents in logs.
      throw new Error('Um registro do LexRadar excede o tamanho seguro de um lote; revise os dados locais.');
    }
    const nextBytes = bytes + leadBytes + (records.length ? 1 : 0);
    if (records.length && (records.length >= maxLeads || nextBytes > maxBytes)) {
      yield { count: records.length, bytes, body: PAYLOAD_PREFIX + records.join(',') + PAYLOAD_SUFFIX };
      emitted = true; records = []; bytes = envelopeBytes;
    }
    bytes += leadBytes + (records.length ? 1 : 0);
    records.push(serialized);
  }
  signal?.throwIfAborted();
  if (records.length || !emitted) yield { count: records.length, bytes, body: PAYLOAD_PREFIX + records.join(',') + PAYLOAD_SUFFIX };
}

async function responseCounts(response) {
  // The import endpoint returns small aggregate counts, never lead records.
  if (!response.ok) {
    await response.body?.cancel().catch(() => {});
    throw new Error(`Bot respondeu HTTP ${response.status}.`);
  }
  if (!(response.headers.get('content-type') || '').includes('application/json') || !response.body) {
    await response.body?.cancel().catch(() => {});
    throw new Error('O bot nao confirmou a importacao em JSON.');
  }
  const reader = response.body.getReader();
  const parts = []; let bytes = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      bytes += value.byteLength;
      if (bytes > RESPONSE_MAX_BYTES) {
        await reader.cancel();
        throw new Error('A confirmacao do bot excede o tamanho seguro.');
      }
      parts.push(value);
    }
  } finally { reader.releaseLock(); }
  let result;
  try { result = JSON.parse(Buffer.concat(parts, bytes).toString('utf8')); }
  catch { throw new Error('O bot nao confirmou a importacao em JSON valido.'); }
  const counts = {};
  for (const key of ['inserted', 'updated', 'ignored', 'imported']) {
    if (Number.isSafeInteger(result?.[key]) && result[key] >= 0) counts[key] = result[key];
  }
  if (!Object.keys(counts).length) throw new Error('O bot nao confirmou as quantidades importadas.');
  return counts;
}

export async function syncBridge(config, { dryRun = false, fetchImpl = fetch, signal } = {}) {
  signal?.throwIfAborted();
  if (!dryRun && !config.bridgeToken) throw new Error('Defina BOT_BRIDGE_TOKEN no arquivo .env local.');
  const state = readLexRadarState(config.lexradarStatePath, { maxBytes: config.bridgeMaxStateBytes });
  const destination = assertSafeDestination(config.botRemoteUrl, config.bridgeAllowRemote);
  const batches = createBridgeBatches(iterateEligibleLeads(state), {
    maxLeads: config.bridgeBatchMaxLeads ?? Math.min(config.bridgeMaxLeads ?? IMPORT_MAX_LEADS, IMPORT_MAX_LEADS),
    maxBytes: config.bridgeBatchMaxBytes ?? DEFAULT_BATCH_MAX_BYTES,
    signal
  });
  const summary = { event: dryRun ? 'bridge.validated' : 'bridge.synced', eligible: 0 };
  const totals = {}; let sentBatches = 0;
  for (const batch of batches) {
    summary.eligible += batch.count;
    if (dryRun) continue;
    signal?.throwIfAborted();
    const timeout = AbortSignal.timeout(config.httpTimeoutMs ?? 15000);
    const response = await fetchImpl(new URL('/api/v1/leads/import', destination), {
      method: 'POST',
      redirect: 'error',
      headers: { authorization: `Bearer ${config.bridgeToken}`, 'content-type': 'application/json', accept: 'application/json' },
      body: batch.body,
      signal: signal ? AbortSignal.any([signal, timeout]) : timeout
    });
    const counts = await responseCounts(response);
    for (const [key, value] of Object.entries(counts)) totals[key] = (totals[key] || 0) + value;
    sentBatches += 1;
  }
  // A failed cycle replays stable source IDs on its next run. The server upserts
  // each ID, including an import whose HTTP confirmation was lost; no deletion
  // or guessed cursor may skip records changed between cycles.
  return dryRun ? summary : { ...summary, ...totals, batches: sentBatches };
}

export async function runBridge(config, { once = false, dryRun = false, signal, fetchImpl = fetch } = {}) {
  do {
    if (signal?.aborted) return;
    try { console.log(JSON.stringify(await syncBridge(config, { dryRun, signal, fetchImpl }))); }
    catch (error) {
      if (signal?.aborted) return;
      console.error(JSON.stringify({ event: 'bridge.failed', error: error.message }));
      if (once || dryRun) throw error;
    }
    if (!once && !dryRun) {
      try { await sleep(config.bridgeIntervalMs, undefined, { signal }); }
      catch (error) { if (signal?.aborted) return; throw error; }
    }
  } while (!once && !dryRun);
}

const isMain = process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href;
if (isMain) {
  const args = new Set(process.argv.slice(2));
  await runBridge(getConfig(), { once: args.has('--once'), dryRun: args.has('--dry-run') });
}
