#!/usr/bin/env bash
set -euo pipefail

cd /opt/lexradar-bot/app
# Keep credentials and customer/provider payloads inside the container.
docker compose --env-file deploy/.env -f deploy/compose.vps.yaml exec -T bot node --input-type=module <<'NODE'
async function read(url, headers = {}) {
  const response = await fetch(url, { headers, signal: AbortSignal.timeout(10000) });
  if (!response.ok) throw new Error(`HTTP ${response.status}`);
  return response.json();
}
try {
  await read('http://127.0.0.1:3100/health');
  await read('http://127.0.0.1:3100/api/status', {
    Authorization: `Bearer ${process.env.BOT_ADMIN_TOKEN}`,
  });
  const provider = await read(`${process.env.EVOLUTION_BASE_URL.replace(/\/$/, '')}/instance/fetchInstances`, {
    Origin: 'http://127.0.0.1:3100', apikey: process.env.EVOLUTION_API_KEY,
  });
  console.log(JSON.stringify({
    healthReachable: true, botStatusReachable: true, providerReachable: true,
    providerInstances: Array.isArray(provider) ? provider.length : null,
    dispatchEnabled: process.env.DISPATCH_ENABLED === 'true',
    attendanceEnabled: process.env.ATTENDANCE_ENABLED === 'true',
  }, null, 2));
} catch (error) {
  console.error(/^HTTP \d{3}$/.test(error.message) ? error.message : 'Validation failed: connection, timeout or response format');
  process.exitCode = 1;
}
NODE

docker compose --env-file deploy/.env -f deploy/compose.vps.yaml ps
