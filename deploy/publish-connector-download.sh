#!/usr/bin/env bash
# Publish an approved beta.6 ZIP and one allowlisted route. Never installs it.
set -euo pipefail
umask 077
zip="${1:?Pass the staged ZIP absolute path}"
candidate="${2:?Pass the staged Caddyfile absolute path}"
zip_sha="${3:?Pass the approved ZIP SHA256}"
baseline_sha=a3d54eaf1274aca3a1d1b19ac3af973149433c617490e1b1efc724659ae38bfc
app=/opt/lexradar-bot/app
backups=/opt/lexradar-bot/backups
downloads="$app/deploy/downloads"
caddy="$app/deploy/Caddyfile"
manifest="$downloads/SHA256SUMS"
filename=LexRadar-Bot-Connector-1.0.0-beta.6.zip
target="$downloads/$filename"
gateway=lexradar-whatsapp-gateway-1
bot=lexradar-whatsapp-bot-1
evolution=lexradar-whatsapp-evolution-1
[[ "$EUID" == 0 && "$zip_sha" =~ ^[A-Fa-f0-9]{64}$ ]] || exit 1
zip_sha="${zip_sha,,}"
for directory in "$app" "$backups" "$downloads"; do
  [[ ! -L "$directory" && "$(realpath -e "$directory")" == "$directory" && -d "$directory" ]] || exit 1
done
for file in "$zip" "$candidate" "$caddy" "$manifest"; do
  [[ "$file" == /* && -f "$file" && ! -L "$file" && "$(realpath -e "$file")" == "$file" ]] || exit 1
done
[[ "$zip" != "$target" && "$candidate" != "$caddy" ]] || exit 1
[[ "$(sha256sum "$zip" | cut -d ' ' -f 1)" == "$zip_sha" ]] || { echo 'ZIP checksum mismatch.' >&2; exit 1; }
[[ "$(sha256sum "$caddy" | cut -d ' ' -f 1)" == "$baseline_sha" ]] || { echo 'Current Caddyfile differs from the approved baseline.' >&2; exit 1; }
exec 9>"$backups/.publish.lock"
flock -n 9 || { echo 'Another publication is in progress.' >&2; exit 1; }
[[ -d "$backups/automatic" && ! -L "$backups/automatic" && "$(realpath -e "$backups/automatic")" == "$backups/automatic" ]] || exit 1
exec 8>"$backups/automatic/.backup.lock"
flock -n 8 || { echo 'Wait for the running backup.' >&2; exit 1; }
[[ "$(sha256sum "$caddy" | cut -d ' ' -f 1)" == "$baseline_sha" ]] || { echo 'Caddyfile changed before the publication lock was acquired.' >&2; exit 1; }

[[ "$(docker inspect --format '{{.State.Running}}' "$gateway")" == true ]] || exit 1
[[ "$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/etc/caddy/Caddyfile"}}{{.Source}} {{.RW}}{{end}}{{end}}' "$gateway")" == "$caddy false" ]] || { echo 'Unexpected gateway configuration mount.' >&2; exit 1; }
[[ "$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/srv/downloads"}}{{.Source}} {{.RW}}{{end}}{{end}}' "$gateway")" == "$downloads false" ]] || { echo 'Unexpected gateway download mount.' >&2; exit 1; }
domain=$(docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "$gateway" | sed -n 's/^BOT_PUBLIC_DOMAIN=//p')
[[ "$domain" =~ ^[A-Za-z0-9.-]+$ && "$domain" == *.* ]] || exit 1
bot_before=$(docker inspect --format '{{.Id}} {{.State.StartedAt}}' "$bot")
evolution_before=$(docker inspect --format '{{.Id}} {{.State.StartedAt}}' "$evolution")
assert_sending_disabled() {
  docker exec "$bot" node -e 'if(process.env.DISPATCH_ENABLED!=="false"||process.env.ATTENDANCE_ENABLED!=="false"||process.env.PANEL_RETENTION_ENABLED!=="false")throw Error("Sending and retention must remain disabled")'
}
assert_sending_disabled

# Validate every existing line and its file without changing old installer entries.
beta6_lines=0
declare -A existing_manifest_files=()
while IFS= read -r line || [[ -n "$line" ]]; do
  [[ -z "$line" ]] && continue
  if [[ "$line" =~ ^([a-fA-F0-9]{64})[[:blank:]]+\*?(LexRadar-Bot-Connector-[A-Za-z0-9._-]+\.zip)$ ]]; then
    digest="${BASH_REMATCH[1],,}"; name="${BASH_REMATCH[2]}"
  else echo 'Unexpected checksum manifest entry.' >&2; exit 1; fi
  [[ -f "$downloads/$name" && ! -L "$downloads/$name" ]] || { echo 'An existing installer is absent or unsupported.' >&2; exit 1; }
  [[ "$(sha256sum "$downloads/$name" | cut -d ' ' -f 1)" == "$digest" ]] || { echo 'An existing installer checksum is invalid.' >&2; exit 1; }
  existing_manifest_files["$name"]=1
  if [[ "$name" == "$filename" ]]; then
    [[ "$digest" == "$zip_sha" ]] || { echo 'Existing beta.6 manifest differs from the approved ZIP.' >&2; exit 1; }
    beta6_lines=$((beta6_lines + 1))
  fi
done < "$manifest"
[[ "$beta6_lines" -le 1 ]] || { echo 'Duplicate beta.6 manifest entry.' >&2; exit 1; }
for version in 2 3 5; do
  legacy="LexRadar-Bot-Connector-1.0.0-beta.$version.zip"
  [[ -f "$downloads/$legacy" && ! -L "$downloads/$legacy" ]] || { echo 'Expected old installer is missing.' >&2; exit 1; }
  [[ "${existing_manifest_files[$legacy]:-0}" == 1 ]] || { echo 'Expected old checksum entry is missing.' >&2; exit 1; }
done
zip_existed=0
if [[ -e "$target" || -L "$target" ]]; then
  [[ -f "$target" && ! -L "$target" && "$(sha256sum "$target" | cut -d ' ' -f 1)" == "$zip_sha" ]] || { echo 'Refusing to overwrite a different beta.6 ZIP.' >&2; exit 1; }
  zip_existed=1
fi

backup=$(mktemp -d "$backups/connector-download-20261104-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX")
[[ ! -L "$backup" && "$(realpath -e "$backup")" == "$backups"/connector-download-20261104-* ]] || exit 1
chmod 700 "$backup"
cp -p "$caddy" "$backup/Caddyfile"
cp -p "$manifest" "$backup/SHA256SUMS"
cp "$candidate" "$backup/Caddyfile.candidate"
(cd "$backup"; sha256sum Caddyfile SHA256SUMS > BASELINE_SHA256SUMS)
printf '%s  %s\n' "$zip_sha" "$filename" > "$backup/approved-installer.sha256"

# The only permitted Caddy change is this exact GET/HEAD route before beta.5.
insertions=0
while IFS= read -r line || [[ -n "$line" ]]; do
  if [[ "$line" == '    @installer5 {' ]]; then
    insertions=$((insertions + 1))
    cat <<'ROUTE'
    @installer6 {
        method GET HEAD
        path /downloads/LexRadar-Bot-Connector-1.0.0-beta.6.zip
    }
    handle @installer6 {
        header Content-Disposition "attachment; filename=LexRadar-Bot-Connector-1.0.0-beta.6.zip"
        uri strip_prefix /downloads
        root * /srv/downloads
        file_server
    }

ROUTE
  fi
  printf '%s\n' "$line"
done < "$backup/Caddyfile" > "$backup/Caddyfile.expected"
[[ "$insertions" == 1 ]] && cmp -s "$backup/Caddyfile.expected" "$backup/Caddyfile.candidate" || { echo 'Candidate must add only the approved beta.6 route.' >&2; exit 1; }
candidate_sha=$(sha256sum "$backup/Caddyfile.candidate" | cut -d ' ' -f 1)
validation_path="/tmp/lexradar-download-$(basename "$backup").caddy"
changed=0
caddy_changed=0
added_zip=0
manifest_stage=''
zip_stage=''
wait_for_health() {
  local status
  for attempt in {1..15}; do
    status=$(curl --silent --output /dev/null --max-time 3 --write-out '%{http_code}' "https://$domain/health") || status=000
    if [[ "$status" == 200 ]]; then return 0; fi
    sleep 1
  done
  echo 'Gateway HTTPS health check failed.' >&2
  return 1
}
cleanup_and_rollback() {
  result=$?
  trap - EXIT
  if [[ "$result" != 0 && "$changed" == 1 ]]; then
    echo 'Download publication failed; restoring the previous gateway configuration and manifest.' >&2
    set +e
    (
      set -e
      [[ "$(realpath -e "$backup")" == "$backups"/connector-download-20261104-* ]]
      (cd "$backup"; sha256sum --check --quiet BASELINE_SHA256SUMS)
      # Preserve the Caddyfile inode: it is an individual read-only bind mount.
      cat "$backup/Caddyfile" > "$caddy"
      chmod --reference="$backup/Caddyfile" "$caddy"
      chown --reference="$backup/Caddyfile" "$caddy"
      restore_manifest=$(mktemp "$downloads/.manifest-rollback-XXXXXX")
      cp -p "$backup/SHA256SUMS" "$restore_manifest"
      mv -T "$restore_manifest" "$manifest"
      if [[ "$added_zip" == 1 ]]; then
        [[ -f "$target" && ! -L "$target" && "$(sha256sum "$target" | cut -d ' ' -f 1)" == "$zip_sha" ]]
        rm -- "$target"
      fi
      if [[ "$caddy_changed" == 1 ]]; then docker restart -t 20 "$gateway" >/dev/null; wait_for_health; fi
      cmp -s "$caddy" "$backup/Caddyfile"
      cmp -s "$manifest" "$backup/SHA256SUMS"
      echo 'Previous gateway configuration and manifest restored; bot and provider unchanged.'
    )
    rollback_result=$?
    set -e
    if [[ "$rollback_result" != 0 ]]; then echo "ROLLBACK NEEDS MANUAL ATTENTION. Protected record: $backup" >&2; fi
  fi
  [[ -z "$manifest_stage" || ! -f "$manifest_stage" ]] || rm -f -- "$manifest_stage"
  [[ -z "$zip_stage" || ! -f "$zip_stage" ]] || rm -f -- "$zip_stage"
  docker exec "$gateway" rm -f "$validation_path" >/dev/null 2>&1 || true
  exit "$result"
}
trap cleanup_and_rollback EXIT
docker cp "$backup/Caddyfile.candidate" "$gateway:$validation_path"
docker exec "$gateway" caddy validate --config "$validation_path" --adapter caddyfile

manifest_stage=$(mktemp "$downloads/.manifest-beta6-XXXXXX")
cp -p "$manifest" "$manifest_stage"
if [[ "$beta6_lines" == 0 ]]; then
  if [[ -s "$manifest_stage" && -n "$(tail -c 1 "$manifest_stage")" ]]; then printf '\n' >> "$manifest_stage"; fi
  printf '%s  %s\n' "$zip_sha" "$filename" >> "$manifest_stage"
fi
changed=1
if [[ "$zip_existed" == 0 ]]; then
  zip_stage=$(mktemp "$downloads/.installer-beta6-XXXXXX")
  install -m 644 "$zip" "$zip_stage"
  [[ "$(sha256sum "$zip_stage" | cut -d ' ' -f 1)" == "$zip_sha" ]]
  [[ ! -e "$target" && ! -L "$target" ]]
  mv -T "$zip_stage" "$target"
  added_zip=1
fi
mv -T "$manifest_stage" "$manifest"
[[ "$(sha256sum "$caddy" | cut -d ' ' -f 1)" == "$baseline_sha" ]] || { echo 'Caddyfile changed during staging.' >&2; exit 1; }
caddy_changed=1
cat "$backup/Caddyfile.candidate" > "$caddy"
[[ "$(sha256sum "$caddy" | cut -d ' ' -f 1)" == "$candidate_sha" ]]
docker restart -t 20 "$gateway" >/dev/null
wait_for_health
curl --fail --silent --show-error --proto '=https' --max-time 120 --output "$backup/downloaded-beta6.zip" "https://$domain/downloads/$filename"
[[ "$(sha256sum "$backup/downloaded-beta6.zip" | cut -d ' ' -f 1)" == "$zip_sha" ]] || { echo 'Public installer checksum mismatch.' >&2; exit 1; }
curl --fail --silent --show-error --proto '=https' --max-time 20 --output "$backup/downloaded-SHA256SUMS" "https://$domain/downloads/SHA256SUMS"
cmp -s "$manifest" "$backup/downloaded-SHA256SUMS"
for version in 2 3 5; do
  curl --fail --silent --show-error --head --proto '=https' --max-time 20 --output /dev/null "https://$domain/downloads/LexRadar-Bot-Connector-1.0.0-beta.$version.zip"
done
[[ "$(docker inspect --format '{{.Id}} {{.State.StartedAt}}' "$bot")" == "$bot_before" && "$(docker inspect --format '{{.Id}} {{.State.StartedAt}}' "$evolution")" == "$evolution_before" ]] || { echo 'An unrelated service changed during download publication.' >&2; exit 1; }
assert_sending_disabled
(cd "$backup"; sha256sum Caddyfile.candidate downloaded-beta6.zip downloaded-SHA256SUMS > PUBLISHED_SHA256SUMS)
printf 'Download verified at %s UTC\n' "$(date -u +%FT%TZ)" > "$backup/COMPLETE"
echo "Approved beta.6 download published; no installation performed. Protected record: $backup"
