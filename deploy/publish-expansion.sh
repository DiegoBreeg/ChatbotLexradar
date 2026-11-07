#!/usr/bin/env bash
# Run only after release approval. Does not change sending flags or other services.
set -euo pipefail
umask 077
archive="${1:-/tmp/lexradar-expansion-20261104.tar.gz}"
expected_sha="${2:?Pass the approved SHA256 as the second argument}"
rollback_mode="${3:-restore-data}"
[[ "$rollback_mode" == restore-data || "$rollback_mode" == preserve-live-data ]] || { echo 'Unknown rollback mode.' >&2; exit 1; }
app=/opt/lexradar-bot/app
releases=/opt/lexradar-bot/releases
backups=/opt/lexradar-bot/backups
container=lexradar-whatsapp-bot-1
volume=lexradar-whatsapp_bot_data
candidate=lexradar-whatsapp-bot:expansion-20261104
previous=lexradar-whatsapp-bot:before-expansion-20261104
[[ "$EUID" == 0 && "$expected_sha" =~ ^[A-Fa-f0-9]{64}$ && -f "$archive" && ! -L "$archive" ]] || exit 1
[[ "$(realpath -e "$app")" == "$app" && ! -L "$app" ]] || exit 1
install -d -m 700 "$releases" "$backups" "$backups/automatic"
[[ "$(realpath -e "$backups")" == "$backups" ]] || exit 1
exec 9>"$backups/.publish.lock"
flock -n 9 || { echo 'Another release is in progress.' >&2; exit 1; }
# Serialize with the nightly consistent backup, which otherwise pauses Evolution.
exec 8>"$backups/automatic/.backup.lock"
flock -n 8 || { echo 'Wait for the running backup before publishing.' >&2; exit 1; }
actual_sha=$(sha256sum "$archive" | cut -d ' ' -f 1)
[[ "${actual_sha,,}" == "${expected_sha,,}" ]] || { echo 'Release checksum mismatch.' >&2; exit 1; }
stage=$(mktemp -d "$releases/expansion-20261104-${actual_sha:0:12}-XXXXXX")
# Reject traversal and all special tar entries before extracting root-owned code.
while IFS= read -r member; do
  [[ "$member" != /* && "$member" != *'..'* && "$member" != *'\\'* ]] || exit 1
  case "$member" in src/*|public/*|docs/*|test/*|client/*|deploy/*|package.json|Dockerfile|RELEASE-MANIFEST.json) ;; *) exit 1 ;; esac
done < <(tar -tzf "$archive")
tar -tvzf "$archive" > "$stage/archive-list.txt"
if grep -qE '^[^-d]' "$stage/archive-list.txt"; then echo 'Unsupported archive entry.' >&2; exit 1; fi
tar -xzf "$archive" --no-same-owner -C "$stage"
[[ -f "$stage/RELEASE-MANIFEST.json" && ! -L "$stage/RELEASE-MANIFEST.json" ]] || exit 1
for script in "$stage"/deploy/*.sh; do bash -n "$script"; done
if [[ "$rollback_mode" == preserve-live-data ]]; then
  # Explicit code-only hotfix mode: storage implementation must be unchanged.
  for storage_file in src/infra/sqlite-store.js src/infra/state-store.js src/infra/json-store.js; do
    cmp -s "$app/$storage_file" "$stage/$storage_file" || { echo 'Code-only rollback requires unchanged storage implementations.' >&2; exit 1; }
  done
  docker exec "$container" node -e 'if(!require("fs").existsSync("/app/data/bot-state.sqlite"))throw Error("Code-only rollback requires existing SQLite storage")'
fi
compose() { docker compose --env-file "$app/deploy/.env" -f "$app/deploy/compose.vps.yaml" -f "$app/deploy/compose.https.yaml" "$@"; }
compose config --quiet
docker compose --env-file "$app/deploy/.env" -f "$stage/deploy/compose.vps.yaml" -f "$app/deploy/compose.https.yaml" config --quiet
docker exec "$container" node -e 'if(process.env.DISPATCH_ENABLED!=="false"||process.env.ATTENDANCE_ENABLED!=="false")throw Error("Disable both sending modes before maintenance")'
actual_volume=$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/app/data"}}{{.Name}}{{end}}{{end}}' "$container")
[[ "$actual_volume" == "$volume" ]] || { echo 'Unexpected bot data volume; publication cancelled.' >&2; exit 1; }
old_image=$(docker inspect --format '{{.Image}}' "$container")
public_domain=$(docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' lexradar-whatsapp-gateway-1 | sed -n 's/^BOT_PUBLIC_DOMAIN=//p')
[[ "$public_domain" =~ ^[A-Za-z0-9.-]+$ && "$public_domain" == *.* ]] || exit 1
docker build -t "$candidate" "$stage"
docker run --rm --network none --entrypoint node "$candidate" --input-type=module -e 'import {DatabaseSync} from "node:sqlite"; const db=new DatabaseSync(":memory:"); if(db.prepare("SELECT 1 AS ok").get().ok!==1)throw Error("SQLite unavailable");db.close();console.log("SQLite runtime capability passed")'
docker compose --env-file "$app/deploy/.env" -f "$stage/deploy/compose.vps.yaml" -f "$app/deploy/compose.https.yaml" config --format json | \
  docker run --rm -i --network none --entrypoint node "$candidate" -e 'let text="";process.stdin.on("data",part=>text+=part);process.stdin.on("end",()=>{const config=JSON.parse(text);const env=config.services.bot.environment;if(env.DISPATCH_ENABLED!=="false"||env.ATTENDANCE_ENABLED!=="false"||env.PANEL_RETENTION_ENABLED!=="false"||(env.BOT_STATE_STORAGE&&env.BOT_STATE_STORAGE!=="sqlite"))throw Error("Candidate sending/storage/retention configuration is unsafe");const mount=config.services.bot.volumes.find(item=>item.target==="/app/data");if(mount?.type!=="volume"||config.volumes[mount.source]?.name!=="lexradar-whatsapp_bot_data")throw Error("Candidate data volume changed");console.log("Candidate configuration keeps sending and retention disabled and preserves the data volume")})'
docker run --rm --network none --user 0 --entrypoint node \
  -v "$stage/test:/app/test:ro" -v "$stage/client:/app/client:ro" -v "$stage/deploy:/app/deploy:ro" \
  "$candidate" --test
candidate_image=$(docker image inspect --format '{{.Id}}' "$candidate")
backup=$(mktemp -d "$backups/expansion-20261104-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX")
[[ "$(realpath -e "$backup")" == "$backups"/expansion-20261104-* && ! -L "$backup" ]] || exit 1
printf '%s\n' "$old_image" > "$backup/previous-image.txt"
printf '%s\n' "$actual_sha" > "$backup/release-sha256.txt"
docker tag "$old_image" "$previous"
source_paths=()
for entry in src public docs test client package.json Dockerfile deploy; do [[ ! -e "$app/$entry" ]] || source_paths+=("$entry"); done
# Snapshot the actual public source (including operational overlays), rather than
# attaching an older release manifest that may no longer describe this host.
docker run --rm -i --network none --user 0 --entrypoint node -v "$app:/source:ro" "$candidate" --input-type=module - > "$backup/RELEASE-MANIFEST.json" <<'MANIFEST'
import fs from 'node:fs';import path from 'node:path';import {createHash} from 'node:crypto';
const files=[];
function collect(relative){const full=path.join('/source',relative),info=fs.lstatSync(full);if(info.isSymbolicLink())throw Error('Unsupported source link');if(info.isDirectory()){for(const name of fs.readdirSync(full).sort())collect(`${relative}/${name}`)}else{if(!info.isFile())throw Error('Unsupported source file');files.push({path:relative,bytes:info.size,sha256:createHash('sha256').update(fs.readFileSync(full)).digest('hex')})}}
for(const name of ['src','public','docs','test','client','package.json','Dockerfile'])if(fs.existsSync(path.join('/source',name)))collect(name);
for(const name of fs.readdirSync('/source/deploy').sort())if(name==='Caddyfile'||/\.(sh|mjs|yaml|service|timer)$/.test(name))collect(`deploy/${name}`);
if(fs.existsSync('/source/deploy/windows'))collect('deploy/windows');
files.sort((a,b)=>a.path.localeCompare(b.path,'en'));console.log(JSON.stringify({schemaVersion:1,release:'rollback-source-snapshot',files},null,2));
MANIFEST
tar -czf "$backup/source.tgz" -C "$app" "${source_paths[@]}" -C "$backup" RELEASE-MANIFEST.json
(cd "$backup"; sha256sum source.tgz > SOURCE_SHA256SUMS)
managed_deploy=(deploy/compose.vps.yaml)
for script in "$stage"/deploy/*.sh "$stage"/deploy/*.mjs; do managed_deploy+=("deploy/$(basename "$script")"); done
original_deploy=()
new_deploy=()
for entry in "${managed_deploy[@]}"; do
  [[ ! -L "$app/$entry" && "$(realpath -m "$app/$entry")" == "$app/$entry" ]] || exit 1
  if [[ -f "$app/$entry" ]]; then original_deploy+=("$entry"); else new_deploy+=("$entry"); fi
done
printf '%s\n' "$rollback_mode" > "$backup/rollback-mode.txt"
docker exec "$container" node -e 'const fs=require("fs");const s=fs.statSync("/app/data");console.log(JSON.stringify({uid:s.uid,gid:s.gid,mode:s.mode&0o7777}))' > "$backup/data-root.json"
stopped=0
rollback() {
  result=$?
  trap - EXIT
  if [[ "$result" != 0 && "$stopped" == 1 ]]; then
    echo 'Publication failed. Preserving failed state and restoring the previous bot.' >&2
    # Keep the strict subshell OUTSIDE a conditional. `if ! (set -e; ...)`
    # suppresses errexit and could continue after a failed stop or restore.
    set +e
    (
      set -e
      [[ "$(realpath -e "$backup")" == "$backups"/expansion-20261104-* && -f "$backup/source.tgz" ]]
      (cd "$backup"; sha256sum --check --quiet SOURCE_SHA256SUMS)
      if docker container inspect "$container" >/dev/null 2>&1; then
        docker stop -t 30 "$container" >/dev/null
        [[ "$(docker inspect --format '{{.State.Running}}' "$container")" == false ]]
        actual_volume=$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/app/data"}}{{.Name}}{{end}}{{end}}' "$container")
        [[ "$actual_volume" == "$volume" ]]
      fi
      [[ "$(docker volume inspect --format '{{.Name}}' "$volume")" == "$volume" ]]
      if [[ -f "$backup/DATA_COMPLETE" ]]; then
        (cd "$backup"; sha256sum --check --quiet DATA_SHA256SUMS; sha256sum --check --quiet SNAPSHOT_SHA256SUMS)
        mkdir -m 700 "$backup/failed-data"
        docker run --rm --network none --user 0 --entrypoint node -v "$volume:/failed:ro" -v "$backup/failed-data:/snapshot" \
          "$candidate" -e 'require("fs").cpSync("/failed","/snapshot",{recursive:true,preserveTimestamps:true})'
        if [[ "$rollback_mode" == preserve-live-data ]]; then
          # The bot is stopped: check a private copy before reopening this newer
          # live state with the previous image. Never discard clients' new writes.
          docker run --rm --network none --user 0 --entrypoint node \
            -v "$volume:/state:ro" -v "$stage/deploy/release-state-check.mjs:/release-state-check.mjs:ro" \
            "$candidate" /release-state-check.mjs snapshot /state > "$backup/state-preserved-on-rollback.json"
        else
          docker run --rm --network none --user 0 --entrypoint node \
            -v "$volume:/restore" -v "$backup/data:/snapshot:ro" -v "$backup/data-root.json:/snapshot-root.json:ro" \
            -v "$stage/deploy/restore-bot-volume.mjs:/restore-bot-volume.mjs:ro" "$candidate" /restore-bot-volume.mjs
        fi
      fi
      mkdir -m 700 "$backup/failed-source"
      for directory in src public docs test client; do
        [[ ! -L "$app/$directory" && "$(realpath -m "$app/$directory")" == "$app/$directory" ]]
        [[ ! -e "$app/$directory" ]] || mv "$app/$directory" "$backup/failed-source/$directory"
      done
      restore_paths=()
      for entry in "${source_paths[@]}"; do [[ "$entry" == deploy ]] || restore_paths+=("$entry"); done
      tar -xzf "$backup/source.tgz" -C "$app" "${restore_paths[@]}" RELEASE-MANIFEST.json
      # Caddyfile/downloads are live bind mounts. Preserve their inodes and the
      # entire deploy directory; restore only files the forward path overwrote.
      mkdir -m 700 "$backup/rollback-deploy"
      if [[ "${#original_deploy[@]}" != 0 ]]; then
        tar -xzf "$backup/source.tgz" -C "$backup/rollback-deploy" "${original_deploy[@]}"
        for entry in "${original_deploy[@]}"; do
          [[ ! -L "$app/$entry" && "$(realpath -m "$app/$entry")" == "$app/$entry" ]]
          cat "$backup/rollback-deploy/$entry" > "$app/$entry"
          chmod --reference="$backup/rollback-deploy/$entry" "$app/$entry"
          chown --reference="$backup/rollback-deploy/$entry" "$app/$entry"
        done
      fi
      for entry in "${new_deploy[@]}"; do
        [[ ! -L "$app/$entry" && "$(realpath -m "$app/$entry")" == "$app/$entry" ]]
        [[ ! -e "$app/$entry" ]] || rm -- "$app/$entry"
      done
      docker tag "$old_image" lexradar-whatsapp-bot:latest
      compose config --quiet
      compose up -d --no-deps --no-build --force-recreate --wait --wait-timeout 120 bot
      docker exec "$container" node -e 'if(process.env.DISPATCH_ENABLED!=="false"||process.env.ATTENDANCE_ENABLED!=="false")throw Error("Sending changed during rollback")'
      if [[ "$rollback_mode" == preserve-live-data ]]; then
        echo 'Previous bot code restored; current live data preserved; provider sessions untouched.'
      else
        echo 'Previous bot and complete previous data restored; provider sessions untouched.'
      fi
    )
    rollback_result=$?
    set -e
    if [[ "$rollback_result" != 0 ]]; then echo "ROLLBACK NEEDS MANUAL ATTENTION. Protected backup: $backup" >&2; fi
  fi
  exit "$result"
}
trap rollback EXIT
stopped=1
compose stop -t 30 bot >/dev/null
mkdir -m 700 "$backup/data"
# This daemon's direct host-directory copy can lose numeric ownership even with
# -a. Its TAR stream retains it; extraction as root preserves private 0600 files.
docker cp -a "$container:/app/data/." - | tar --same-owner --same-permissions -xf - -C "$backup/data"
[[ ! -e "$backup/data/connector-activation/.lock" ]] || { echo 'Activation mutation is in progress; maintenance cancelled.' >&2; exit 1; }
docker run --rm --network none --user 0 --entrypoint node \
  -v "$backup/data:/state:ro" -v "$stage/deploy/release-state-check.mjs:/release-state-check.mjs:ro" \
  "$candidate" /release-state-check.mjs snapshot /state > "$backup/state-before.json"
(cd "$backup"; find data -type f -print0 | sort -z | xargs -0 sha256sum > DATA_SHA256SUMS; sha256sum data-root.json state-before.json > SNAPSHOT_SHA256SUMS)
touch "$backup/DATA_COMPLETE"
mkdir -m 700 "$backup/replaced-source"
for directory in src public docs test client; do
  [[ ! -L "$app/$directory" && "$(realpath -m "$app/$directory")" == "$app/$directory" ]]
  [[ ! -e "$app/$directory" ]] || mv "$app/$directory" "$backup/replaced-source/$directory"
  cp -a "$stage/$directory" "$app/$directory"
done
cp "$stage/package.json" "$stage/Dockerfile" "$stage/RELEASE-MANIFEST.json" "$app/"
cp "$stage/deploy/compose.vps.yaml" "$app/deploy/compose.vps.yaml"
# Preserve gateway configuration, downloads, environment, QR sessions and volumes.
for script in "$stage"/deploy/*.sh "$stage"/deploy/*.mjs; do install -m 700 "$script" "$app/deploy/$(basename "$script")"; done
compose config --quiet
docker tag "$candidate_image" lexradar-whatsapp-bot:latest
compose up -d --no-deps --no-build --force-recreate --wait --wait-timeout 120 bot
[[ "$(docker inspect --format '{{.Image}}' "$container")" == "$candidate_image" ]]
docker exec "$container" node -e 'const fs=require("fs");if(process.env.DISPATCH_ENABLED!=="false"||process.env.ATTENDANCE_ENABLED!=="false"||process.env.PANEL_RETENTION_ENABLED!=="false")throw Error("Sending or retention changed");if(!fs.existsSync("/app/data/bot-state.sqlite"))throw Error("SQLite migration missing");console.log("Both sending modes and retention remain disabled; SQLite is present")'
healthy=0
for attempt in {1..15}; do
  status=$(curl --silent --output /dev/null --max-time 3 --write-out '%{http_code}' "https://$public_domain/health") || status=000
  if [[ "$status" == 200 ]]; then healthy=1; break; fi
  sleep 1
done
[[ "$healthy" == 1 ]] || { echo 'HTTPS health check failed.' >&2; exit 1; }
docker cp "$backup/state-before.json" "$container:/tmp/release-before-20261104.json"
docker exec -i --user 0 "$container" node --input-type=module - compare /app/data /tmp/release-before-20261104.json < "$stage/deploy/release-state-check.mjs"
docker exec --user 0 "$container" node -e 'require("fs").unlinkSync("/tmp/release-before-20261104.json")'
printf 'Release verified at %s\n' "$(date -u +%FT%TZ)" > "$backup/COMPLETE"
printf '%s\n' "$backup" > "$backups/expansion-latest.txt.tmp"
mv "$backups/expansion-latest.txt.tmp" "$backups/expansion-latest.txt"
echo "Release published with sending disabled. Protected rollback snapshot: $backup"
