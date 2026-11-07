#!/usr/bin/env bash
# Explicit fresh installation on the new VPS. Does not import synthetic data or
# delete/overwrite any previous application, volume, session or credential.
set -euo pipefail
umask 077
archive="${1:?Pass the release archive}"
expected_sha="${2:?Pass its approved SHA256}"
[[ "$EUID" == 0 && "$(hostname -s)" == srv2131161 && "$expected_sha" =~ ^[a-f0-9]{64}$ ]]
[[ -f "$archive" && ! -L "$archive" && "$(sha256sum "$archive" | cut -d ' ' -f 1)" == "$expected_sha" ]]
app=/opt/lexradar-bot/app
[[ ! -e "$app" ]] || { echo 'An application already exists; inspect it before proceeding.' >&2; exit 1; }
[[ -z "$(docker ps -aq --filter label=com.docker.compose.project=lexradar-whatsapp)" ]]
for volume in bot_data evolution_instances postgres_data redis_data gateway_data gateway_config; do
  if docker volume inspect "lexradar-whatsapp_$volume" >/dev/null 2>&1; then echo 'A production volume already exists; do not overwrite.' >&2; exit 1; fi
done
while IFS= read -r member; do
  [[ "$member" != /* && "$member" != *'..'* && "$member" != *'\'* ]]
  case "$member" in src/*|public/*|docs/*|test/*|client/*|deploy/*|package.json|Dockerfile|RELEASE-MANIFEST.json) ;; *) exit 1 ;; esac
done < <(tar -tzf "$archive")
listing=$(tar -tvzf "$archive")
if printf '%s\n' "$listing" | grep -qE '^[^-d]'; then echo 'Unsupported archive entry.' >&2; exit 1; fi
install -d -m 700 "$app"
tar -xzf "$archive" --no-same-owner -C "$app"
for script in "$app"/deploy/*.sh; do bash -n "$script"; done
bash "$app/deploy/generate-vps-env.sh" "$app/deploy/.env"
cat >> "$app/deploy/.env" <<'ENV'
ATTENDANCE_ENABLED=false
PANEL_RETENTION_ENABLED=false
BOT_PUBLIC_DOMAIN=srv2131161.hstgr.cloud
ENV
chmod 600 "$app/deploy/.env"
compose() { docker compose --env-file "$app/deploy/.env" -f "$app/deploy/compose.vps.yaml" -f "$app/deploy/compose.https.yaml" "$@"; }
compose config --quiet
compose build bot
docker run --rm --network none --user 0 --entrypoint node \
  -v "$app/test:/app/test:ro" -v "$app/client:/app/client:ro" -v "$app/deploy:/app/deploy:ro" \
  lexradar-whatsapp-bot:latest --test
compose up -d --no-build --wait --wait-timeout 240
docker exec lexradar-whatsapp-bot-1 node -e 'for(const k of ["DISPATCH_ENABLED","ATTENDANCE_ENABLED","PANEL_RETENTION_ENABLED"])if(process.env[k]!=="false")throw Error("Unexpected enabled mode");if(process.env.CONNECTOR_ACTIVATION_ENABLED!=="true")throw Error("Activation disabled");console.log(JSON.stringify({freshInstallation:true,dispatchEnabled:false,attendanceEnabled:false,retentionEnabled:false,activationEnabled:true}))'
echo 'Fresh production installation started; old data, activation registry and WhatsApp sessions remain pending recovery.'
