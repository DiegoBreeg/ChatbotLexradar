import test from 'node:test';
import assert from 'node:assert/strict';
import path from 'node:path';
import { spawnSync } from 'node:child_process';

test('Windows launcher recovers an orphaned proxy without reinstalling or starting duplicate workers', { skip: process.platform !== 'win32' }, () => {
  const result = spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.resolve('test/windows-startup-recovery.ps1')], {
    encoding: 'utf8', windowsHide: true, timeout: 20000
  });
  assert.equal(result.error, undefined);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /Windows startup recovery checks passed/);
});

test('Windows updater R4 preserves current activation without a new code and rolls back failures', { skip: process.platform !== 'win32' }, () => {
  const result = spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.resolve('test/windows-updater-r4-fixture.ps1')], {
    encoding: 'utf8', windowsHide: true, timeout: 90000
  });
  assert.equal(result.error, undefined);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /Windows updater R4 isolated core checks passed/);
});

test('Windows updater R4 worker accepts an existing activation without a code and keeps reports private', { skip: process.platform !== 'win32' }, () => {
  const result = spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.resolve('test/windows-updater-r4-worker.ps1')], {
    encoding: 'utf8', windowsHide: true, timeout: 30000
  });
  assert.equal(result.error, undefined);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /reused-no-code/);
});

test('Windows updater R4 Update button starts the existing-installation flow with an empty code', { skip: process.platform !== 'win32' }, () => {
  const result = spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', path.resolve('test/windows-updater-r4-gui.ps1')], {
    encoding: 'utf8', windowsHide: true, timeout: 15000
  });
  assert.equal(result.error, undefined);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /Windows updater R4 GUI empty-code click passed/);
});
