import fs from 'node:fs/promises';
import path from 'node:path';
import os from 'node:os';

const MAX_BODY_BYTES = 5 * 1024 * 1024; // 5MB
const TMP_DB_PATH = path.join(os.tmpdir(), 'ddc-gas-control-v2-db.json');

// In-memory store persisted across warm serverless invocations
let memoryDb = null;

function applyCors(req, res, methods) {
  const origin = req.headers.origin;
  const host = req.headers.host || '';
  const allowedEnv = (process.env.ALLOWED_ORIGINS || '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);

  if (origin) {
    let allowed = false;
    try {
      const originUrl = new URL(origin);
      const originHost = originUrl.host.toLowerCase();
      if (
        (host && originHost === host.toLowerCase()) ||
        (process.env.VERCEL_URL && originHost === process.env.VERCEL_URL.toLowerCase()) ||
        originUrl.hostname === 'localhost' ||
        originUrl.hostname === '127.0.0.1' ||
        allowedEnv.includes(origin)
      ) {
        allowed = true;
      }
    } catch (_) {
      allowed = false;
    }
    if (allowed) {
      res.setHeader('Access-Control-Allow-Origin', origin);
      res.setHeader('Vary', 'Origin');
    }
  }
  res.setHeader('Access-Control-Allow-Methods', methods);
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, Authorization, X-Expected-Revision');
  res.setHeader('Allow', methods);
}

async function readDb() {
  if (memoryDb) return memoryDb;
  try {
    const raw = await fs.readFile(TMP_DB_PATH, 'utf8');
    const parsed = JSON.parse(raw);
    if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
      memoryDb = parsed;
      return memoryDb;
    }
  } catch (_) {}
  return null;
}

async function writeDbAtomic(obj) {
  memoryDb = obj;
  const tmpFile = `${TMP_DB_PATH}.tmp.${process.pid}.${Date.now()}`;
  try {
    await fs.writeFile(tmpFile, JSON.stringify(obj), 'utf8');
    await fs.rename(tmpFile, TMP_DB_PATH);
  } catch (_) {
    try {
      await fs.unlink(tmpFile);
    } catch (_) {}
  }
}

function validateStorePayload(data) {
  if (!data || typeof data !== 'object' || Array.isArray(data)) {
    return 'Payload phải là đối tượng JSON hợp lệ.';
  }
  if (!Array.isArray(data.gases) || !Array.isArray(data.requests) || !Array.isArray(data.transactions)) {
    return 'Payload phải chứa các mảng gases, requests và transactions.';
  }
  return null;
}

export default async function handler(req, res) {
  applyCors(req, res, 'GET, POST, OPTIONS');
  res.setHeader('Cache-Control', 'no-store');

  if (req.method === 'OPTIONS') {
    return res.status(204).end();
  }

  if (req.method === 'GET') {
    const current = await readDb();
    return res.status(200).json(current || {});
  }

  if (req.method !== 'POST') {
    return res.status(405).json({ ok: false, error: 'Method not allowed' });
  }

  try {
    let bodyObj;
    if (typeof req.body === 'string') {
      if (!req.body.trim()) {
        return res.status(400).json({ ok: false, error: 'Body không được để trống.' });
      }
      if (Buffer.byteLength(req.body, 'utf8') > MAX_BODY_BYTES) {
        return res.status(413).json({ ok: false, error: 'Dữ liệu vượt quá giới hạn 5MB.' });
      }
      try {
        bodyObj = JSON.parse(req.body);
      } catch (_) {
        return res.status(400).json({ ok: false, error: 'Dữ liệu JSON không hợp lệ.' });
      }
    } else if (req.body && typeof req.body === 'object') {
      const serializedSize = Buffer.byteLength(JSON.stringify(req.body), 'utf8');
      if (serializedSize > MAX_BODY_BYTES) {
        return res.status(413).json({ ok: false, error: 'Dữ liệu vượt quá giới hạn 5MB.' });
      }
      bodyObj = req.body;
    } else {
      return res.status(400).json({ ok: false, error: 'Body không được để trống.' });
    }

    const validationError = validateStorePayload(bodyObj);
    if (validationError) {
      return res.status(400).json({ ok: false, error: validationError });
    }

    const current = await readDb();
    const currentRev = current && Number.isFinite(Number(current.revision)) ? Number(current.revision) : 0;

    const expectedHeader = req.headers['x-expected-revision'];
    if (expectedHeader !== undefined && expectedHeader !== '') {
      const expectedRev = Number(expectedHeader);
      if (!Number.isFinite(expectedRev)) {
        return res.status(400).json({ ok: false, error: 'X-Expected-Revision không hợp lệ.' });
      }
      if (current && expectedRev !== currentRev) {
        return res.status(409).json({
          ok: false,
          conflict: true,
          error: 'Dữ liệu đã được cập nhật bởi thiết bị khác.',
          currentRevision: currentRev,
          serverState: current
        });
      }
    }

    const nextRev = Number.isFinite(Number(bodyObj.revision)) && Number(bodyObj.revision) > currentRev
      ? Number(bodyObj.revision)
      : currentRev + 1;

    const toSave = { ...bodyObj, revision: nextRev };
    await writeDbAtomic(toSave);

    return res.status(200).json({ ok: true, revision: nextRev });
  } catch (err) {
    return res.status(500).json({ ok: false, error: err.message || 'Lỗi máy chủ khi lưu dữ liệu.' });
  }
}
