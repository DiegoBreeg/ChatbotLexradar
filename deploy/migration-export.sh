#!/usr/bin/env bash
# Default inventory is read-only. Export never stops or restarts real services.
# Usage: migration-export.sh [inventory | export]
set -euo pipefail
umask 077
mode="${1:-inventory}"
[[ "$mode" == inventory || "$mode" == export ]] || { echo 'Select inventory or export.' >&2; exit 1; }
[[ "$#" -le 1 ]] || { echo 'Unknown migration export arguments.' >&2; exit 1; }
[[ "$EUID" == 0 ]] || { echo 'Run as root to inspect numeric ownership.' >&2; exit 1; }
app=/opt/lexradar-bot/app
backups=/opt/lexradar-bot/backups
project=lexradar-whatsapp
services=(bot evolution postgres redis gateway)
volume_keys=(bot_data evolution_instances postgres_data redis_data gateway_data gateway_config)
volume_services=(bot evolution postgres redis gateway gateway)
volume_destinations=(/app/data /evolution/instances /var/lib/postgresql/data /data /data /config)
declare -A ids=() images=() references=() states=() fences=() volumes=() image_set=()
fail() { echo "$1" >&2; exit 1; }
regular_path() { [[ -f "$1" && ! -L "$1" && "$(realpath -e "$1")" == "$1" ]]; }
directory_path() { [[ -d "$1" && ! -L "$1" && "$(realpath -e "$1")" == "$1" ]]; }
directory_path "$app" || fail 'Unexpected application directory.'
regular_path "$app/deploy/.env" || fail 'Private application configuration is missing or unsupported.'
regular_path "$app/deploy/Caddyfile" || fail 'Gateway configuration is missing or unsupported.'
directory_path "$app/deploy/downloads" || fail 'Installer download directory is missing or unsupported.'
for service in "${services[@]}"; do
  record=$(docker inspect --format '{{.Id}}|{{.Image}}|{{.Config.Image}}|{{.State.Status}}|{{.State.StartedAt}}|{{.State.FinishedAt}}' "$project-$service-1" 2>/dev/null) || fail 'An expected application container is missing.'
  IFS='|' read -r id image reference state started finished <<< "$record"
  [[ "$id" =~ ^[a-f0-9]{64}$ && "$image" =~ ^sha256:[a-f0-9]{64}$ && "$reference" =~ ^[A-Za-z0-9][A-Za-z0-9./_:@-]*$ ]] || fail 'Unsupported container identity.'
  [[ "$state" == running || "$state" == exited || "$state" == created || "$state" == restarting || "$state" == paused ]] || fail 'Unsupported container state.'
  ids["$service"]="$id"; images["$service"]="$image"; references["$service"]="$reference"; states["$service"]="$state"
  fences["$service"]="$id|$state|$started|$finished"
  [[ "$(docker image inspect --format '{{.Id}}' "$image" 2>/dev/null)" == "$image" ]] || fail 'A container image is unavailable locally.'
  image_set["$image"]=1
done
for index in "${!volume_keys[@]}"; do
  key="${volume_keys[$index]}"; service="${volume_services[$index]}"; destination="${volume_destinations[$index]}"
  mount=$(docker inspect --format "{{range .Mounts}}{{if eq .Destination \"$destination\"}}{{.Type}}|{{.Name}}|{{.RW}}{{end}}{{end}}" "${ids[$service]}" 2>/dev/null) || fail 'Cannot inspect an application volume.'
  [[ "$mount" == "volume|${project}_$key|true" ]] || fail 'An application volume differs from the approved layout.'
  volumes["$key"]="${project}_$key"
  [[ "$(docker volume inspect --format '{{.Name}}|{{.Driver}}' "${volumes[$key]}" 2>/dev/null)" == "${volumes[$key]}|local" ]] || fail 'Unsupported application volume driver.'
done
external_writers() {
  local container known service mounts kind source key listing conflicts=0
  local -a active=()
  listing=$(docker ps --quiet 2>/dev/null) || return 1
  mapfile -t active <<< "$listing"
  for container in "${active[@]}"; do
    [[ -n "$container" ]] || continue
    known=0
    for service in "${services[@]}"; do [[ "${ids[$service]}" != "$container"* ]] || known=1; done
    [[ "$known" == 0 ]] || continue
    mounts=$(docker inspect --format '{{range .Mounts}}{{if .RW}}{{if eq .Type "volume"}}volume|{{.Name}}{{else if eq .Type "bind"}}bind|{{.Source}}{{end}}{{println}}{{end}}{{end}}' "$container" 2>/dev/null) || return 1
    while IFS='|' read -r kind source; do
      if [[ "$kind" == volume ]]; then
        for key in "${volume_keys[@]}"; do [[ "$source" != "${volumes[$key]}" ]] || conflicts=$((conflicts + 1)); done
      elif [[ "$kind" == bind && ( "$source" == "$app" || "$source" == "$app/"* || "$source" == / || "$app" == "$source/"* ) ]]; then
        conflicts=$((conflicts + 1))
      fi
    done <<< "$mounts"
  done
  printf '%s\n' "$conflicts"
}
other_writers=$(external_writers) || fail 'Cannot inspect other volume writers.'
for destination in /etc/caddy/Caddyfile /srv/downloads; do
  expected="$app/deploy/Caddyfile"; [[ "$destination" != /srv/downloads ]] || expected="$app/deploy/downloads"
  mount=$(docker inspect --format "{{range .Mounts}}{{if eq .Destination \"$destination\"}}{{.Type}}|{{.Source}}|{{.RW}}{{end}}{{end}}" "${ids[gateway]}" 2>/dev/null) || fail 'Cannot inspect a gateway bind mount.'
  [[ "$mount" == "bind|$expected|false" ]] || fail 'A gateway bind mount differs from the approved layout.'
done
previous_image=$(docker image inspect --format '{{.Id}}' lexradar-whatsapp-bot:before-expansion-20261104 2>/dev/null) || previous_image=''
if [[ -n "$previous_image" ]]; then
  [[ "$previous_image" =~ ^sha256:[a-f0-9]{64}$ ]] || fail 'Unsupported previous image identity.'
  image_set["$previous_image"]=1
fi
flags=$(docker inspect --format '{{range .Config.Env}}{{if eq . "DISPATCH_ENABLED=false"}}dispatch=false;{{end}}{{if eq . "ATTENDANCE_ENABLED=false"}}attendance=false;{{end}}{{if eq . "PANEL_RETENTION_ENABLED=false"}}retention=false;{{end}}{{end}}' "${ids[bot]}" 2>/dev/null) || fail 'Cannot inspect sending controls.'
flags_disabled=false
if [[ "$flags" == *'dispatch=false;'* && "$flags" == *'attendance=false;'* && "$flags" == *'retention=false;'* ]]; then flags_disabled=true; fi
config_disabled=false
if awk '
  BEGIN{safe=1}
  /^[[:space:]]*(export[[:space:]]+)?(DISPATCH_ENABLED|ATTENDANCE_ENABLED|PANEL_RETENTION_ENABLED)[[:space:]]*=/ {
    value=$0;sub(/^[^=]*=/,"",value);sub(/[[:space:]]+#.*$/,"",value);gsub(/^[[:space:]]+|[[:space:]]+$/,"",value);
    if(value!="false"&&value!="\"false\""&&value!="\047false\047")safe=0
  }
  END{exit safe?0:1}
' "$app/deploy/.env"; then config_disabled=true; fi
running=0; stopped=0
for service in "${services[@]}"; do
  if [[ "${states[$service]}" == exited || "${states[$service]}" == created ]]; then stopped=$((stopped + 1)); else running=$((running + 1)); fi
done
manifest_present=false
regular_path "$app/RELEASE-MANIFEST.json" && manifest_present=true
ready=false
[[ "$stopped" == 5 && "$other_writers" == 0 && "$flags_disabled" == true && "$config_disabled" == true && "$manifest_present" == true ]] && ready=true
if [[ "$mode" == inventory ]]; then
  printf '{"mode":"inventory","services":5,"activeServices":%s,"stoppedServices":%s,"otherWriterMounts":%s,"volumes":6,"exactImages":%s,"releaseManifestPresent":%s,"runtimeSendingDisabled":%s,"configuredSendingDisabled":%s,"readyForColdExport":%s}\n' "$running" "$stopped" "$other_writers" "${#image_set[@]}" "$manifest_present" "$flags_disabled" "$config_disabled" "$ready"
  exit 0
fi
[[ "$ready" == true ]] || fail 'Cold export requires all five writers stopped, the current release manifest, and sending/retention disabled. No service was changed.'
directory_path "$backups" && directory_path "$backups/automatic" || fail 'Unexpected backup directories.'
exec 9>"$backups/.publish.lock"
flock -n 9 || fail 'Another publication or migration export is in progress.'
exec 8>"$backups/automatic/.backup.lock"
flock -n 8 || fail 'A consistent backup is in progress.'
assert_frozen() {
  local service current
  for service in "${services[@]}"; do
    current=$(docker inspect --format '{{.Id}}|{{.State.Status}}|{{.State.StartedAt}}|{{.State.FinishedAt}}' "$project-$service-1" 2>/dev/null) || return 1
    [[ "$current" == "${fences[$service]}" ]] || return 1
  done
  [[ "$(external_writers)" == 0 ]]
}
assert_frozen || fail 'Container state changed before export. No service was changed.'
bundle=$(mktemp -d "$backups/migration-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX")
[[ ! -L "$bundle" && "$(realpath -e "$bundle")" == "$backups"/migration-* ]] || fail 'Unexpected export directory.'
chmod 700 "$bundle"
mkdir "$bundle/volumes" "$bundle/metadata" "$bundle/reference" "$bundle/errors"
cleanup() {
  result=$?
  trap - EXIT
  if [[ "$result" != 0 ]]; then echo 'Migration export incomplete; protected files retained. No production service was started or restarted.' >&2; fi
  exit "$result"
}
trap cleanup EXIT
for service in "${services[@]}"; do printf '%s\t%s\t%s\t%s\t%s\n' "$service" "${ids[$service]}" "${images[$service]}" "${references[$service]}" "${states[$service]}"; done > "$bundle/metadata/services.tsv"
for key in "${volume_keys[@]}"; do printf '%s\t%s\n' "$key" "${volumes[$key]}"; done > "$bundle/metadata/volumes.tsv"
# These protected records intentionally include effective environment/arguments,
# which can contain secrets. Never print them or publish the migration bundle.
for service in "${services[@]}"; do docker inspect "${ids[$service]}" > "$bundle/metadata/runtime-$service.json" 2> "$bundle/errors/runtime-$service.log"; done
for key in "${volume_keys[@]}"; do docker volume inspect "${volumes[$key]}" > "$bundle/metadata/volume-$key.json" 2> "$bundle/errors/volume-$key.log"; done
printf '%s\n' "$previous_image" > "$bundle/metadata/previous-bot-image.txt"
docker version --format '{{.Server.Version}}' > "$bundle/metadata/docker-version.txt" 2> "$bundle/errors/docker-version.log"
uname -m > "$bundle/metadata/architecture.txt"

# Inspect a source tree without writing it, record root ownership and reject
# unsupported entries or links escaping its own root before constructing TAR.
inspect_tree() {
  local mount="$1" output="$2" error_log="$3"
  docker run --pull=never --rm --network none --user 0 --entrypoint node -v "$mount:/source:ro" "${images[bot]}" -e '
    const fs=require("fs"),path=require("path"),root="/source",info=fs.lstatSync(root);
    if(!info.isDirectory()||info.isSymbolicLink())throw Error("Unsupported source root");
    let files=0,directories=0,links=0;const pending=[root];
    while(pending.length){const directory=pending.pop();directories++;for(const name of fs.readdirSync(directory)){const file=path.join(directory,name),s=fs.lstatSync(file);if(s.isSymbolicLink()){const target=fs.realpathSync(file);if(target!==root&&!target.startsWith(root+path.sep))throw Error("Escaping source link");links++;}else if(s.isDirectory())pending.push(file);else if(s.isFile())files++;else throw Error("Unsupported source entry");}}
    console.log(JSON.stringify({uid:info.uid,gid:info.gid,mode:info.mode&0o7777,files,directories,links}));
  ' > "$output" 2> "$error_log"
}
validate_tar() {
  local archive="$1" list="$2" member
  tar -tf "$archive" > "$list" 2> "$bundle/errors/tar-validation.log" || return 1
  while IFS= read -r member || [[ -n "$member" ]]; do
    [[ -n "$member" && "$member" != /* && "$member" != *'\'* && ! "$member" =~ (^|/)\.\.(/|$) ]] || return 1
  done < "$list"
}

echo 'Exporting private application source and installer downloads.'
inspect_tree "$app" "$bundle/metadata/app-root.json" "$bundle/errors/app-tree.log" || fail 'Application tree validation failed; inspect the protected error record.'
tar -cpf "$bundle/application.tar" -C "$app" . 2> "$bundle/errors/app-tar.log" || fail 'Application archive failed; inspect the protected error record.'
validate_tar "$bundle/application.tar" "$bundle/metadata/application-members.txt" || fail 'Application archive has unsupported member paths.'
assert_frozen || fail 'A source writer changed during application export.'
for key in "${volume_keys[@]}"; do
  inspect_tree "${volumes[$key]}" "$bundle/metadata/$key-root.json" "$bundle/errors/$key-tree.log" || fail 'Volume tree validation failed; inspect the protected error record.'
  docker run --pull=never --rm --network none --user 0 --entrypoint tar -v "${volumes[$key]}:/source:ro" "${images[bot]}" -cpf - -C /source . > "$bundle/volumes/$key.tar" 2> "$bundle/errors/$key-tar.log" || fail 'Volume archive failed; inspect the protected error record.'
  validate_tar "$bundle/volumes/$key.tar" "$bundle/metadata/$key-members.txt" || fail 'Volume archive has unsupported member paths.'
  assert_frozen || fail 'A source writer changed during volume export.'
done
echo 'Exporting the exact local container images.'
mapfile -t exact_images < <(printf '%s\n' "${!image_set[@]}" | sort)
docker image save --output "$bundle/images.tar" "${exact_images[@]}" 2> "$bundle/errors/image-save.log" || fail 'Exact image export failed; inspect the protected error record.'
validate_tar "$bundle/images.tar" "$bundle/metadata/image-members.txt" || fail 'Image archive has unsupported member paths.'

# Reference only: do not replay firewall/SSH rules automatically on the new host.
mkdir "$bundle/reference/systemd" "$bundle/reference/firewall" "$bundle/reference/host-config"
for unit in lexradar-backup.service lexradar-backup.timer lexradar-monitor.service lexradar-monitor.timer; do
  systemctl cat "$unit" > "$bundle/reference/systemd/$unit.txt" 2> "$bundle/errors/$unit.log" || true
  { systemctl is-enabled "$unit" || true; systemctl is-active "$unit" || true; } > "$bundle/reference/systemd/$unit.status.txt" 2>> "$bundle/errors/$unit.log"
done
for file in /etc/docker/daemon.json /etc/nftables.conf /etc/ssh/sshd_config; do
  if [[ -f "$file" ]]; then cp -pL "$file" "$bundle/reference/host-config/$(basename "$file")"; fi
done
for directory in /etc/ufw /etc/iptables /etc/ssh/sshd_config.d; do
  if [[ -d "$directory" && ! -L "$directory" ]]; then
    inspect_tree "$directory" "$bundle/metadata/$(basename "$directory")-root.json" "$bundle/errors/$(basename "$directory")-tree.log" || fail 'Host reference tree validation failed.'
    tar -cpf "$bundle/reference/$(basename "$directory").tar" -C "$directory" . 2> "$bundle/errors/$(basename "$directory")-tar.log"
    validate_tar "$bundle/reference/$(basename "$directory").tar" "$bundle/metadata/$(basename "$directory")-members.txt" || fail 'Host reference archive has unsupported member paths.'
  fi
done
for command in nft iptables-save ip6tables-save ufw; do
  if command -v "$command" >/dev/null 2>&1; then
    case "$command" in
      nft) nft list ruleset > "$bundle/reference/firewall/nft.txt" 2> "$bundle/errors/nft.log" || true ;;
      ufw) ufw status verbose > "$bundle/reference/firewall/ufw.txt" 2> "$bundle/errors/ufw.log" || true ;;
      *) "$command" > "$bundle/reference/firewall/$command.txt" 2> "$bundle/errors/$command.log" || true ;;
    esac
  fi
done

# PostgreSQL is deliberately not started here. The cold physical volume and its
# exact image are authoritative; a logical restore drill belongs on the target.
logical_dump=false
assert_frozen || fail 'A source writer changed before export completion.'
docker run --pull=never --rm --network none --user 0 --entrypoint node -v "$bundle:/bundle:ro" "${images[bot]}" -e '
  const fs=require("fs");const lines=file=>fs.readFileSync(file,"utf8").trim().split("\n").filter(Boolean);
  const services=lines("/bundle/metadata/services.tsv").map(line=>{const[service,containerId,imageId,imageReference,state]=line.split("\t");return{service,containerId,imageId,imageReference,state}});
  const volumes=lines("/bundle/metadata/volumes.tsv").map(line=>{const[key,name]=line.split("\t");return{key,name,archive:`volumes/${key}.tar`,root:JSON.parse(fs.readFileSync(`/bundle/metadata/${key}-root.json`,"utf8"))}});
  console.log(JSON.stringify({schemaVersion:1,kind:"cold-migration-export",services,volumes,application:{archive:"application.tar",includesPrivateConfiguration:true,includesDownloads:true,root:JSON.parse(fs.readFileSync("/bundle/metadata/app-root.json","utf8"))},imagesArchive:"images.tar",previousBotImage:fs.readFileSync("/bundle/metadata/previous-bot-image.txt","utf8").trim()||null,architecture:fs.readFileSync("/bundle/metadata/architecture.txt","utf8").trim(),dockerVersion:fs.readFileSync("/bundle/metadata/docker-version.txt","utf8").trim(),logicalDump:process.argv[1]==="true",productionServicesStarted:false,restoreMustKeepOnlyOneEvolutionActive:true},null,2));
' "$logical_dump" > "$bundle/MIGRATION-MANIFEST.json" 2> "$bundle/errors/manifest.log"
(cd "$bundle"; find . -type f ! -name SHA256SUMS ! -name COMPLETE -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS)
printf 'Cold migration export complete at %s UTC; source services remain stopped.\n' "$(date -u +%FT%TZ)" > "$bundle/COMPLETE"
echo "Migration export complete: 6 volumes, exact images, private application and host references; logicalDump=$logical_dump."
echo "Protected bundle: $bundle"
