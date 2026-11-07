#!/usr/bin/env bash
set -euo pipefail
umask 077
app=/opt/lexradar-bot/app
backup=$("$app/deploy/backup-vps.sh")
"$app/deploy/verify-backup-vps.sh" "$backup"
printf '%s\n' "$backup" > /opt/lexradar-bot/backups/verified-latest.txt
# Keep 14 days of complete backups; never touch releases or manual snapshots.
root=$(realpath /opt/lexradar-bot/backups/automatic)
[[ "$root" == /opt/lexradar-bot/backups/automatic ]] || exit 1
while IFS= read -r -d '' candidate; do
  [[ -f "$candidate/COMPLETE" && "$candidate" != "$backup" && ! -L "$candidate" ]] || continue
  resolved=$(realpath "$candidate")
  [[ "$resolved" == "$root"/backup-* ]] || exit 1
  rm -rf -- "$resolved"
done < <(find "$root" -mindepth 1 -maxdepth 1 -type d -name 'backup-*' -mtime +14 -print0)
