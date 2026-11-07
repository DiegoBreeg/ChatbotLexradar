#!/usr/bin/env bash
# Consistent backup; pauses bot/Evolution briefly, never enables dispatch.
set -euo pipefail
umask 077
[[ "$EUID" == 0 ]] || { echo 'Run the backup as root to preserve numeric ownership.' >&2; exit 1; }
APP_DIR="${1:-/opt/lexradar-bot/app}"
BACKUP_ROOT="${2:-/opt/lexradar-bot/backups/automatic}"
cd "$APP_DIR"
compose=(docker compose --env-file deploy/.env -f deploy/compose.vps.yaml)
mkdir -p "$BACKUP_ROOT"
chmod 700 "$BACKUP_ROOT"
exec 9>"$BACKUP_ROOT/.backup.lock"
flock -n 9 || { echo 'Backup already running.' >&2; exit 1; }
backup_dir=$(mktemp -d "$BACKUP_ROOT/backup-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX")
bot_id=$("${compose[@]}" ps -q bot)
evolution_id=$("${compose[@]}" ps -q evolution)
[[ -n "$bot_id" && -n "$evolution_id" ]] || { echo 'Services must be running.' >&2; exit 1; }
# Record mount-root metadata while exec is still available. The archive stream
# retains numeric ownership; explicit tar extraction preserves descendant modes.
docker exec "$bot_id" node -e 'const fs=require("fs");const s=fs.lstatSync("/app/data");if(!s.isDirectory()||s.isSymbolicLink())throw Error("Invalid data root");console.log(JSON.stringify({uid:s.uid,gid:s.gid,mode:s.mode&0o7777}))' > "$backup_dir/bot-data-root.json"
docker exec "$evolution_id" node -e 'const fs=require("fs");const s=fs.lstatSync("/evolution/instances");if(!s.isDirectory()||s.isSymbolicLink())throw Error("Invalid session root");console.log(JSON.stringify({uid:s.uid,gid:s.gid,mode:s.mode&0o7777}))' > "$backup_dir/evolution-instances-root.json"
restart_required=0
restart_services() {
  if [[ "$restart_required" == 1 ]]; then
    "${compose[@]}" start evolution bot >/dev/null
  fi
}
trap restart_services EXIT
# Mark before stop so partial failures still restart the original services.
restart_required=1
"${compose[@]}" stop -t 30 bot evolution >/dev/null
mkdir -p "$backup_dir/bot-data" "$backup_dir/evolution-instances" "$backup_dir/config"
# Direct container-to-host `docker cp -a` still produced root-owned files on the
# deployed Docker version. Its TAR stream retains the original UID/GID, so use
# explicit extraction as root instead of the CLI's host-directory extraction.
docker cp -a "$bot_id:/app/data/." - | tar --same-owner --same-permissions -xf - -C "$backup_dir/bot-data"
docker cp -a "$evolution_id:/evolution/instances/." - | tar --same-owner --same-permissions -xf - -C "$backup_dir/evolution-instances"
"${compose[@]}" exec -T postgres pg_dump -U evolution -d evolution -Fc > "$backup_dir/evolution.pgdump"
cp deploy/.env deploy/compose.vps.yaml "$backup_dir/config/"
for config in deploy/compose.https.yaml deploy/https.env deploy/Caddyfile; do
  [[ ! -f "$config" ]] || cp "$config" "$backup_dir/config/"
done
docker inspect --format '{{.Image}}' "$bot_id" > "$backup_dir/bot-image.txt"
git rev-parse HEAD > "$backup_dir/source-revision.txt" 2>/dev/null || printf 'unversioned\n' > "$backup_dir/source-revision.txt"
restart_services
restart_required=0
# The root-owned 0700 parent protects every backup entry. Keep data/session
# permissions intact: rewriting them can make group-readable files unrestorable.
chmod 700 "$backup_dir"
chmod -R go-rwx "$backup_dir/config"
(cd "$backup_dir"; find . -type f ! -name SHA256SUMS ! -name COMPLETE -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS)
printf 'Backup complete at %s UTC\n' "$(date -u +%FT%TZ)" > "$backup_dir/COMPLETE"
echo "$backup_dir"
