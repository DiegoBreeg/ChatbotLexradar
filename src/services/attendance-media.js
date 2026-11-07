import fs from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';

const MAX_AUDIO_BYTES = 10 * 1024 * 1024;
const MIME_TYPES = new Set(['audio/ogg', 'audio/mpeg', 'audio/mp4', 'audio/webm', 'audio/wav']);
const ATTACHMENT_TYPES = new Set(['application/pdf', 'image/png', 'image/jpeg', 'image/webp', 'text/plain', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet']);

export function safeFileName(value, fallback = 'arquivo') {
  const name = String(value || fallback).split(/[\\/]/).at(-1).replace(/[\x00-\x1f\x7f-\x9f"<>:|?*]/g, '_').trim().slice(0, 180);
  return name && name !== '.' && name !== '..' ? name : fallback;
}

export function decodeAttachment(media) {
  const mimeType = String(media?.mimetype || media?.mimeType || '').split(';')[0];
  const encoded = String(media?.base64 || '').replace(/^data:[^;]+;base64,/, '');
  if (!ATTACHMENT_TYPES.has(mimeType) || encoded.length > Math.ceil(MAX_AUDIO_BYTES / 3) * 4 || encoded.length % 4 !== 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(encoded)) throw new Error('Arquivo inválido, formato não permitido ou maior que 10 MB.');
  const bytes = Buffer.from(encoded, 'base64');
  if (!bytes.length || bytes.length > MAX_AUDIO_BYTES || bytes.toString('base64') !== encoded) throw new Error('Arquivo inválido ou maior que 10 MB.');
  const valid = mimeType === 'application/pdf' ? bytes.subarray(0, 5).toString() === '%PDF-'
    : mimeType === 'image/png' ? bytes.subarray(0, 8).equals(Buffer.from([137,80,78,71,13,10,26,10]))
    : mimeType === 'image/jpeg' ? bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255
    : mimeType === 'image/webp' ? bytes.subarray(0, 4).toString() === 'RIFF' && bytes.subarray(8, 12).toString() === 'WEBP'
    : mimeType === 'text/plain' ? !bytes.includes(0)
    : bytes[0] === 80 && bytes[1] === 75;
  if (!valid) throw new Error('O conteúdo do arquivo não corresponde ao formato informado.');
  return { bytes, mimeType, fileName: safeFileName(media?.fileName) };
}

export function decodeAudio(media) {
  const mimeType = String(media?.mimetype || media?.mimeType || '').split(';')[0];
  const encoded = String(media?.base64 || '').replace(/^data:[^;]+;base64,/, '');
  if (!MIME_TYPES.has(mimeType) || encoded.length > Math.ceil(MAX_AUDIO_BYTES / 3) * 4 || encoded.length % 4 !== 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(encoded)) throw new Error('Áudio inválido ou maior que 10 MB.');
  const bytes = Buffer.from(encoded, 'base64');
  if (!bytes.length || bytes.length > MAX_AUDIO_BYTES || bytes.toString('base64') !== encoded) throw new Error('Áudio inválido ou maior que 10 MB.');
  return { bytes, mimeType };
}

export class AttendanceMediaStore {
  constructor({ dataDir, evolution }) {
    this.directory = path.join(dataDir, 'attendance-media');
    this.evolution = evolution;
    this.pending = new Map();
    this.pendingWrites = new Map();
    this.removed = new Set();
  }
  key(conversation, message) {
    if (!conversation?.id || !conversation?.instance || !message?.id) throw new Error('Referência de áudio inválida.');
    return crypto.createHash('sha256').update(JSON.stringify([conversation.id, conversation.instance, message.id])).digest('hex');
  }
  async put(conversation, message, media) {
    const key = this.key(conversation, message);
    if (this.removed.has(key)) throw Object.assign(new Error('Arquivo removido do histórico.'), { status: 410 });
    const result = !message.type || message.type === 'audio' ? decodeAudio(media) : decodeAttachment(media);
    const operation = (async () => {
      await fs.mkdir(this.directory, { recursive: true, mode: 0o700 });
      if (this.removed.has(key)) throw Object.assign(new Error('Arquivo removido do histórico.'), { status: 410 });
      const data = Buffer.concat([Buffer.from(`${result.mimeType}\n`), result.bytes]);
      const temporary = path.join(this.directory, `${key}.${crypto.randomUUID()}.tmp`);
      try {
        await fs.writeFile(temporary, data, { flag: 'wx', mode: 0o600 });
        if (this.removed.has(key)) throw Object.assign(new Error('Arquivo removido do histórico.'), { status: 410 });
        await fs.rename(temporary, path.join(this.directory, `${key}.audio`));
        return result;
      } finally { await fs.rm(temporary, { force: true }); }
    })();
    if (!this.pendingWrites.has(key)) this.pendingWrites.set(key, new Set());
    this.pendingWrites.get(key).add(operation);
    try { return await operation; }
    finally { const writes = this.pendingWrites.get(key); writes?.delete(operation); if (!writes?.size) this.pendingWrites.delete(key); }
  }
  async get(conversation, message) {
    const key = this.key(conversation, message);
    if (this.removed.has(key)) throw Object.assign(new Error('Arquivo removido do histórico.'), { status: 410 });
    const file = path.join(this.directory, `${key}.audio`);
    try {
      const stat = await fs.stat(file);
      if (stat.size > MAX_AUDIO_BYTES + 256) throw new Error('Cache de mídia excede o limite.');
      const data = await fs.readFile(file);
      if (this.removed.has(key)) throw Object.assign(new Error('Arquivo removido do histórico.'), { status: 410 });
      const newline = data.indexOf(10);
      const mimeType = newline > 0 && newline < 256 ? data.subarray(0, newline).toString() : '';
      if (!(!message.type || message.type === 'audio' ? MIME_TYPES : ATTACHMENT_TYPES).has(mimeType) || data.length <= newline + 1) throw new Error('Cache de mídia inválido.');
      return { bytes: data.subarray(newline + 1), mimeType };
    } catch (error) {
      if (error.code !== 'ENOENT') throw error;
    }
    if (this.removed.has(key)) throw Object.assign(new Error('Arquivo removido do histórico.'), { status: 410 });
    if (!message.mediaKey) throw new Error('Áudio indisponível.');
    if (!this.pending.has(key)) {
      const operation = this.evolution.getAudio(conversation.instance, message.mediaKey).then(media => this.put(conversation, message, media)).finally(() => this.pending.delete(key));
      this.pending.set(key, operation);
    }
    return this.pending.get(key);
  }
  async remove(conversation, message) {
    const key = this.key(conversation, message);
    this.removed.add(key);
    // A download already in progress must finish before its cache is removed.
    try { await this.pending.get(key); } catch { /* The failed fetch left no valid cache. */ }
    await Promise.allSettled([...(this.pendingWrites.get(key) || [])]);
    await fs.rm(path.join(this.directory, `${key}.audio`), { force: true });
  }
}
