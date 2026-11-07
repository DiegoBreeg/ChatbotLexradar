import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { AttendanceMediaStore, decodeAudio } from '../src/services/attendance-media.js';

test('media cache survives restart dedupes fetch and rejects invalid content', async t => {
  const dataDir = await fs.mkdtemp(path.join(os.tmpdir(), 'attendance-media-'));
  t.after(() => fs.rm(dataDir, { recursive: true, force: true }));
  let requests = 0;
  const evolution = { async getAudio() { requests++; return { mimetype: 'audio/ogg', base64: 'YWJj' }; } };
  const cache = new AttendanceMediaStore({ dataDir, evolution });
  const conversation = { id: '../../unsafe', instance: 'line' };
  const message = { id: '../../message', mediaKey: { id: 'source-id' } };
  const results = await Promise.all([cache.get(conversation, message), cache.get(conversation, message)]);
  assert.equal(requests, 1);
  assert.equal(results[0].bytes.toString(), 'abc');
  assert.equal(results[1].mimeType, 'audio/ogg');
  const files = await fs.readdir(path.join(dataDir, 'attendance-media'));
  assert.match(files[0], /^[a-f0-9]{64}\.audio$/);
  const restarted = new AttendanceMediaStore({ dataDir, evolution });
  assert.equal((await restarted.get(conversation, message)).bytes.toString(), 'abc');
  assert.equal(requests, 1);
  assert.throws(() => decodeAudio({ mimeType: 'text/html', base64: 'YWJj' }));
  assert.throws(() => decodeAudio({ mimeType: 'audio/ogg', base64: 'https://evil.example' }));
  assert.throws(() => decodeAudio({ mimeType: 'audio/ogg', base64: 'YQ' }));
  assert.throws(() => decodeAudio({ mimeType: 'audio/ogg', base64: Buffer.alloc(10 * 1024 * 1024 + 1).toString('base64') }));
});

test('deleting media while an uncached read or write is starting prevents cache resurrection', async t => {
  const dataDir = await fs.mkdtemp(path.join(os.tmpdir(), 'attendance-media-race-'));
  t.after(() => fs.rm(dataDir, { recursive: true, force: true }));
  const cache = new AttendanceMediaStore({ dataDir, evolution: { async getAudio() { return { mimetype: 'audio/ogg', base64: 'YWJj' }; } } });
  const conversation = { id: 'c', instance: 'line' };
  const message = { id: 'm', type: 'audio', mediaKey: { id: 'source-id' } };
  const reading = cache.get(conversation, message);
  const rejectedRead = assert.rejects(reading, error => error.status === 410);
  await cache.remove(conversation, message);
  await rejectedRead;
  await assert.rejects(fs.stat(path.join(dataDir, 'attendance-media', `${cache.key(conversation,message)}.audio`)), error => error.code === 'ENOENT');
  const writingMessage = { ...message, id: 'writing' };
  const writing = cache.put(conversation, writingMessage, { mimeType: 'audio/ogg', base64: 'YWJj' });
  const rejectedWrite = assert.rejects(writing, error => error.status === 410);
  await cache.remove(conversation, writingMessage);
  await rejectedWrite;
  await assert.rejects(fs.stat(path.join(dataDir, 'attendance-media', `${cache.key(conversation,writingMessage)}.audio`)), error => error.code === 'ENOENT');
});
