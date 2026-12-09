import http from 'node:http';
import { getConfig } from './config.js';
import { createHandler } from './app.js';
import { createStateStore } from './infra/state-store.js';
import { EvolutionClient } from './integrations/evolution-client.js';
import { BotService } from './services/bot-service.js';
import { LeadDeletionService } from './services/lead-deletion-service.js';
import { ActivationService } from './activation/service.js';
import { AttendanceService } from './services/attendance-service.js';
import { TeamAccessService } from './services/team-access-service.js';
import { AttendanceMediaStore } from './services/attendance-media.js';
import { ExpansionService } from './services/expansion-service.js';
import { TemperatureService } from './services/temperature-service.js';
import { RetentionService } from './services/retention-service.js';
import { ReviewService } from './services/review-service.js';
import { TestSendService } from './services/test-send-service.js';

const config = getConfig();
if (!config.adminToken || !config.bridgeToken) throw new Error('Defina BOT_ADMIN_TOKEN e BOT_BRIDGE_TOKEN no arquivo .env.');
const store = createStateStore(config.dataDir, process.env.BOT_STATE_STORAGE || 'sqlite'); store.load();
const evolution = new EvolutionClient({
  baseUrl: config.evolutionBaseUrl,
  apiKey: config.evolutionApiKey,
  webhookUrl: config.evolutionWebhookUrl,
  webhookSecret: config.evolutionWebhookSecret,
  timeoutMs: config.httpTimeoutMs
});
const temperatureService = new TemperatureService({ store });
const service = new BotService({ store, evolution, dispatchEnabled: config.dispatchEnabled, temperatureService });
const attendance = new AttendanceService({ store, evolution, attendanceEnabled: config.attendanceEnabled });
const team = new TeamAccessService({ store });
const mediaStore = new AttendanceMediaStore({ dataDir: config.dataDir, evolution });
const expansion = new ExpansionService({ store });
// This opt-in stays off until the owner confirms the scope of history cleanup.
const retention = new RetentionService({ store, mediaStore, enabled: process.env.PANEL_RETENTION_ENABLED === 'true' });
const review = new ReviewService({ store });
const leadDeletion = new LeadDeletionService({ store, review });
const testSend = new TestSendService({ store, evolution, botService: service });
const activation = config.activationEnabled ? new ActivationService({ dataDir: config.dataDir }).load() : undefined;
const server = http.createServer(createHandler({ service, config, activation, attendance, team, mediaStore, expansion, temperatureService, retention, review, leadDeletion, testSend }));
server.requestTimeout = 30_000;
server.headersTimeout = 15_000;
const timer = setInterval(() => service.tick().catch(error => {
  console.error(JSON.stringify({ event: 'worker.failed', code: /^[A-Z0-9_]{1,40}$/.test(error.code || '') ? error.code : 'WORKER_ERROR' }));
}), config.workerIntervalMs); timer.unref();
let cleaningMedia = false;
const cleanupTimer = setInterval(async () => {
  if (cleaningMedia || !store.state.mediaCleanupPending?.length) return;
  cleaningMedia = true;
  try { await retention.cleanup(store.state.mediaCleanupPending.slice(0, 200)); }
  catch { console.error(JSON.stringify({ event: 'media.cleanup-pending' })); }
  finally { cleaningMedia = false; }
}, 60000); cleanupTimer.unref();

server.listen(config.port, config.host, () => {
  console.log(JSON.stringify({ event: 'server.started', host: config.host, port: config.port, dispatchEnabled: config.dispatchEnabled }));
});

function shutdown(signal) { clearInterval(timer); clearInterval(cleanupTimer); server.close(() => { store.close?.(); process.exit(0); }); setTimeout(() => { store.close?.(); process.exit(1); }, 5000).unref(); console.log(JSON.stringify({ event: 'server.stopping', signal })); }
process.on('SIGINT', () => shutdown('SIGINT'));
process.on('SIGTERM', () => shutdown('SIGTERM'));
