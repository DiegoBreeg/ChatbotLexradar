import fs from 'node:fs';
import path from 'node:path';
import assert from 'node:assert/strict';

// This helper is only launched by publish-expansion.sh after it verifies the
// stopped bot and its exact named volume. No host filesystem path is deleted.
const target = '/restore';
const source = '/snapshot';
for (const directory of [target, source]) {
  const info = fs.lstatSync(directory);
  assert.ok(info.isDirectory() && !info.isSymbolicLink());
  assert.equal(fs.realpathSync(directory), directory);
}
assert.ok(fs.existsSync(`${source}/bot-state.json`) || fs.existsSync(`${source}/bot-state.sqlite`), 'Snapshot has no bot state');
const ownership = JSON.parse(fs.readFileSync('/snapshot-root.json', 'utf8'));
assert.ok(Number.isInteger(ownership.uid) && ownership.uid >= 0 && Number.isInteger(ownership.gid) && ownership.gid >= 0);
assert.ok(Number.isInteger(ownership.mode) && ownership.mode >= 0 && ownership.mode <= 0o7777);
function verifyTree(directory) {
  for (const name of fs.readdirSync(directory)) {
    const file = path.join(directory, name); const info = fs.lstatSync(file);
    assert.ok(!info.isSymbolicLink() && (info.isFile() || info.isDirectory()), 'Snapshot contains an unsupported file');
    if (info.isDirectory()) verifyTree(file);
  }
}
verifyTree(source);
// Exact restoration is necessary: copying over the old JSON alone would leave
// a failed migration's SQLite/WAL behind and select that stale DB next time.
for (const name of fs.readdirSync(target)) fs.rmSync(path.join(target, name), { recursive: true, force: false });
fs.cpSync(source, target, { recursive: true, preserveTimestamps: true });
function restoreOwnership(sourceDirectory, destinationDirectory) {
  for (const name of fs.readdirSync(sourceDirectory)) {
    const original = path.join(sourceDirectory, name); const restored = path.join(destinationDirectory, name);
    const info = fs.lstatSync(original);
    fs.chownSync(restored, info.uid, info.gid); fs.chmodSync(restored, info.mode & 0o7777);
    if (info.isDirectory()) restoreOwnership(original, restored);
  }
}
restoreOwnership(source, target);
fs.chownSync(target, ownership.uid, ownership.gid); fs.chmodSync(target, ownership.mode);
if (!fs.existsSync(`${source}/bot-state.sqlite`)) {
  for (const name of ['bot-state.sqlite', 'bot-state.sqlite-wal', 'bot-state.sqlite-shm', 'bot-state.pre-sqlite.json']) {
    if (!fs.existsSync(path.join(source, name))) assert.ok(!fs.existsSync(path.join(target, name)), 'New migration file survived rollback');
  }
}
console.log('Previous bot data restored exactly; new migration files removed.');
