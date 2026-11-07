#!/usr/bin/env bash
# Isolated filesystem fixtures; does not contact Docker, systemd or production.
set -euo pipefail
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/../deploy/monitor-vps.sh"
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
root="$fixture/automatic"
marker="$fixture/verified-latest.txt"
backup="$root/backup-fixture"
mkdir -p "$backup"
printf 'complete\n' > "$backup/COMPLETE"
printf 'checksum-fixture\n' > "$backup/SHA256SUMS"
printf '%s\n' "$backup" > "$marker"
check_verified_backup "$marker" "$root"
echo 'PASS fresh complete backup'

printf '%s\n' "$root/backup-missing" > "$marker"
if check_verified_backup "$marker" "$root"; then echo 'FAIL missing target accepted'; exit 1; fi
echo 'PASS missing target rejected'

printf '%s\n' "$backup" > "$marker"
touch -d '27 hours ago' "$backup/COMPLETE"
if check_verified_backup "$marker" "$root"; then echo 'FAIL old backup accepted'; exit 1; fi
echo 'PASS recent pointer to old backup rejected'
touch "$backup/COMPLETE"
touch -d '27 hours ago' "$marker"
if check_verified_backup "$marker" "$root"; then echo 'FAIL stale verification accepted'; exit 1; fi
echo 'PASS old verification rejected'
touch "$marker"

mv "$backup/COMPLETE" "$backup/INCOMPLETE"
if check_verified_backup "$marker" "$root"; then echo 'FAIL incomplete backup accepted'; exit 1; fi
echo 'PASS incomplete backup rejected'
mv "$backup/INCOMPLETE" "$backup/COMPLETE"

outside="$fixture/elsewhere"
mkdir "$outside"
ln -s "$outside" "$root/backup-link"
printf '%s\n' "$root/backup-link" > "$marker"
if check_verified_backup "$marker" "$root"; then echo 'FAIL linked backup accepted'; exit 1; fi
echo 'PASS linked target rejected'

printf '%s\n%s\n' "$backup" "$backup" > "$marker"
if check_verified_backup "$marker" "$root"; then echo 'FAIL multi-line pointer accepted'; exit 1; fi
echo 'PASS malformed pointer rejected'

printf '%s\n' "$backup" > "$marker"
touch -d '10 minutes' "$marker"
if check_verified_backup "$marker" "$root"; then echo 'FAIL future verification accepted'; exit 1; fi
echo 'PASS future verification rejected'

touch "$marker"
: > "$backup/SHA256SUMS"
if check_verified_backup "$marker" "$root"; then echo 'FAIL empty checksums accepted'; exit 1; fi
echo 'PASS empty checksums rejected'
