#!/usr/bin/env bash
set -euo pipefail

check_verified_backup() {
  local marker="$1" root="$2" backup resolved now modified file
  local -a paths=()
  [[ -f "$marker" && ! -L "$marker" ]] || return 1
  mapfile -t paths < "$marker"
  [[ "${#paths[@]}" == 1 ]] || return 1
  backup="${paths[0]}"
  [[ "$backup" == "$root"/backup-* && -d "$backup" && ! -L "$backup" ]] || return 1
  resolved=$(realpath -e -- "$backup") || return 1
  [[ "$resolved" == "$root"/backup-* ]] || return 1
  [[ -f "$backup/COMPLETE" && ! -L "$backup/COMPLETE" && -s "$backup/SHA256SUMS" ]] || return 1
  now=$(date +%s)
  # A freshly touched pointer must not hide an old or missing backup.
  for file in "$marker" "$backup/COMPLETE"; do
    modified=$(stat -c %Y -- "$file") || return 1
    [[ "$modified" =~ ^[0-9]+$ ]] || return 1
    (( now - modified <= 93600 && modified - now <= 300 )) || return 1
  done
}

main() {
  local failed=0 name container running used
  for name in bot evolution postgres redis gateway; do
    container="lexradar-whatsapp-$name-1"
    running=$(docker inspect --format '{{.State.Running}}' "$container" 2>/dev/null) || running=false
    [[ "$running" == true ]] || failed=1
    printf 'service=%s running=%s\n' "$name" "$running"
  done
  curl --fail --silent --show-error --max-time 10 http://127.0.0.1:3100/health >/dev/null || failed=1
  used=$(df --output=pcent /opt/lexradar-bot | tail -1 | tr -dc '0-9') || used=unknown
  printf 'disk_used_percent=%s\n' "$used"
  [[ "$used" =~ ^[0-9]+$ && "$used" -lt 85 ]] || failed=1
  systemctl is-active --quiet lexradar-backup.timer || failed=1
  if ! check_verified_backup /opt/lexradar-bot/backups/verified-latest.txt /opt/lexradar-bot/backups/automatic; then
    echo 'backup_verification_missing_or_stale=true'
    failed=1
  fi
  if [[ "$failed" != 0 ]]; then echo 'monitor_status=attention_required' >&2; return 1; fi
  echo 'monitor_status=healthy'
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then main "$@"; fi
