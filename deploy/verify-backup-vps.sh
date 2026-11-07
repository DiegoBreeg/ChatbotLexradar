#!/usr/bin/env bash
# Non-destructive verification, including database restoration into an isolated
# temporary PostgreSQL container. Does not modify the production stack.
set -euo pipefail
umask 077
backup_dir="${1:?Pass an absolute backup directory}"
[[ "$backup_dir" = /* && -f "$backup_dir/COMPLETE" && -f "$backup_dir/SHA256SUMS" ]] || { echo 'Incomplete backup.' >&2; exit 1; }
(cd "$backup_dir"; sha256sum --check --quiet SHA256SUMS)
docker run --rm --network none -v "$backup_dir/bot-data:/backup:ro" node:22-alpine node -e '
const fs=require("fs");
if(fs.existsSync("/backup/bot-state.sqlite")) {
 const {DatabaseSync}=require("node:sqlite");
 // Work on a disposable copy so WAL recovery never writes into the backup.
 fs.cpSync("/backup", "/tmp/bot-restore", {recursive:true});
 const db=new DatabaseSync("/tmp/bot-restore/bot-state.sqlite");
 if(db.prepare("PRAGMA integrity_check").get().integrity_check!=="ok") throw Error("Invalid SQLite backup");
 const root=JSON.parse(db.prepare("SELECT value FROM metadata WHERE key=?").get("root").value);
 const layout=JSON.parse(db.prepare("SELECT value FROM metadata WHERE key=?").get("layout").value);
 if(root.schemaVersion!==1 || !layout.arrays.includes("leads") || !layout.arrays.includes("jobs")) throw Error("Invalid bot state");
 if(db.prepare("PRAGMA foreign_key_check").all().length) throw Error("Invalid message references");
 for(const row of db.prepare("SELECT data FROM records UNION ALL SELECT data FROM conversations UNION ALL SELECT data FROM messages").iterate()) JSON.parse(row.data);
 db.close();
 console.log("SQLite backup integrity and stored records validated.");
} else {
 const state=JSON.parse(fs.readFileSync("/backup/bot-state.json","utf8"));
 if(state.schemaVersion!==1 || !Array.isArray(state.leads) || !Array.isArray(state.jobs)) throw Error("Invalid bot state");
}
function inspect(dir){for(const file of fs.readdirSync(dir,{withFileTypes:true})){
 const path=dir+"/"+file.name;
 if(file.isDirectory()){if(file.name===".lock") throw Error("Activation lock in backup; investigate interrupted mutation");inspect(path);}
 else if(file.name.endsWith(".json")){
  const parsed=JSON.parse(fs.readFileSync(path,"utf8"));
  if(file.name==="credentials.json" && (parsed.schemaVersion!==1 || !Array.isArray(parsed.installations) || !Array.isArray(parsed.codes))) throw Error("Invalid activation registry");
 }
}}
inspect("/backup");
console.log("Bot JSON validated; activation/configuration files preserved.");'
container="lexradar-restore-drill-$(date +%s)-$$"
cleanup() { docker rm -fv "$container" >/dev/null 2>&1 || true; }
trap cleanup EXIT
docker run -d --name "$container" --network none -e POSTGRES_HOST_AUTH_METHOD=trust postgres:15-alpine >/dev/null
ready=0
for attempt in {1..30}; do
  # The image first starts a temporary Unix-socket-only server while initdb
  # completes. Wait for TCP so that this temporary server cannot satisfy the
  # readiness check immediately before it shuts down for the final startup.
  if docker exec "$container" pg_isready -h 127.0.0.1 -U postgres >/dev/null 2>&1; then ready=1; break; fi
  sleep 1
done
[[ "$ready" == 1 ]] || { echo 'Restore database did not start.' >&2; exit 1; }
docker exec "$container" createdb -U postgres restore_drill
docker exec -i "$container" pg_restore --exit-on-error --no-owner --no-acl -U postgres -d restore_drill < "$backup_dir/evolution.pgdump"
echo 'Backup integrity and isolated PostgreSQL restoration passed. Production untouched.'
