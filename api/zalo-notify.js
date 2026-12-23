/**
 * Vercel Serverless Function: POST /api/zalo-notify
 * Dispatches gas approval notifications to:
 *  - mode = "simulate": Local simulation response
 *  - mode = "webhook": Any Zalo Bot relay / n8n / zca-js / custom webhook URL (SSRF-protected)
 *  - mode = "zalo_oa": Official Zalo OA Group Messaging API (GMF)
 */
import dns from 'node:dns/promises';
import net from 'node:net';

const FETCH_TIMEOUT_MS = 10000;

function applyCors(req, res) {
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
  res.setHeader('Access-Control-Allow-Methods', 'POST, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, Authorization');
  res.setHeader('Allow', 'POST, OPTIONS');
}

function isPrivateOrBlockedIp(ip) {
  if (!ip) return true;
  const cleanIp = ip.replace(/^\[|\]$/g, '').toLowerCase();

  // IPv4-mapped IPv6 (e.g. ::ffff:127.0.0.1)
  if (cleanIp.startsWith('::ffff:')) {
    return isPrivateOrBlockedIp(cleanIp.slice(7));
  }

  const version = net.isIP(cleanIp);
  if (version === 4) {
    const parts = cleanIp.split('.').map(Number);
    if (parts.length !== 4 || parts.some((n) => !Number.isInteger(n) || n < 0 || n > 255)) return true;
    const [a, b] = parts;
    if (a === 0) return true; // 0.0.0.0/8
    if (a === 10) return true; // 10.0.0.0/8
    if (a === 127) return true; // 127.0.0.0/8 loopback
    if (a === 169 && b === 254) return true; // 169.254.0.0/16 link-local & cloud metadata
    if (a === 172 && b >= 16 && b <= 31) return true; // 172.16.0.0/12
    if (a === 192 && b === 168) return true; // 192.168.0.0/16
    if (a === 100 && b >= 64 && b <= 127) return true; // 100.64.0.0/10 CGNAT
    if (a >= 224) return true; // multicast/reserved
    return false;
  }

  if (version === 6) {
    if (cleanIp === '::1' || cleanIp === '::') return true;
    if (cleanIp.startsWith('fc') || cleanIp.startsWith('fd')) return true; // fc00::/7 ULA
    if (/^fe[89ab]/.test(cleanIp)) return true; // fe80::/10 link-local
    return false;
  }

  return false;
}

async function validateWebhookUrl(rawUrl) {
  let parsed;
  try {
    parsed = new URL(rawUrl);
  } catch (_) {
    return { ok: false, error: 'Webhook URL không đúng định dạng.' };
  }

  if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
    return { ok: false, error: 'Webhook URL phải sử dụng giao thức http:// hoặc https://.' };
  }

  const host = parsed.hostname.toLowerCase().replace(/^\[|\]$/g, '');
  if (
    !host ||
    host === 'localhost' ||
    host.endsWith('.localhost') ||
    host.endsWith('.local') ||
    host.endsWith('.internal') ||
    host === 'metadata.google.internal' ||
    host === 'metadata'
  ) {
    return { ok: false, error: 'Webhook URL không được trỏ tới địa chỉ nội bộ hoặc localhost.' };
  }

  if (net.isIP(host)) {
    if (isPrivateOrBlockedIp(host)) {
      return { ok: false, error: 'Webhook URL không được trỏ tới địa chỉ IP nội bộ hoặc metadata.' };
    }
    return { ok: true };
  }

  try {
    const records = await dns.lookup(host, { all: true });
    for (const rec of records) {
      if (isPrivateOrBlockedIp(rec.address)) {
        return { ok: false, error: 'Webhook URL phân giải tới địa chỉ IP nội bộ bị chặn.' };
      }
    }
  } catch (_) {
    // Allow fetch to report DNS failure as 502 if hostname cannot be resolved
  }

  return { ok: true };
}

async function fetchWithTimeout(url, options, timeoutMs = FETCH_TIMEOUT_MS) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    return await fetch(url, { ...options, signal: controller.signal });
  } finally {
    clearTimeout(timer);
  }
}

export default async function handler(req, res) {
  applyCors(req, res);

  if (req.method === 'OPTIONS') {
    return res.status(204).end();
  }

  if (req.method !== 'POST') {
    return res.status(405).json({ ok: false, error: 'Method not allowed' });
  }

  let body;
  if (typeof req.body === 'string') {
    if (!req.body.trim()) {
      return res.status(400).json({ ok: false, error: 'Dữ liệu JSON không được để trống.' });
    }
    try {
      body = JSON.parse(req.body);
    } catch (_) {
      return res.status(400).json({ ok: false, error: 'Dữ liệu JSON không hợp lệ.' });
    }
  } else {
    body = req.body;
  }

  if (!body || typeof body !== 'object' || Array.isArray(body)) {
    return res.status(400).json({ ok: false, error: 'Payload phải là đối tượng JSON hợp lệ.' });
  }

  try {
    const {
      mode = 'webhook',
      webhookUrl,
      webhookToken,
      oaAccessToken,
      oaGroupId,
      groupName,
      message,
      data
    } = body;

    if (typeof message !== 'string' || !message.trim()) {
      return res.status(400).json({ ok: false, error: 'Thiếu nội dung tin nhắn (message).' });
    }

    if (mode === 'simulate') {
      return res.status(200).json({ ok: true, detail: 'Chế độ mô phỏng.' });
    }

    if (mode === 'webhook') {
      const targetUrl = webhookUrl || process.env.ZALO_WEBHOOK_URL;
      if (!targetUrl) {
        return res.status(400).json({ ok: false, error: 'Chưa cấu hình Webhook URL cho Bot Zalo.' });
      }
      const urlCheck = await validateWebhookUrl(targetUrl);
      if (!urlCheck.ok) {
        return res.status(400).json({ ok: false, error: urlCheck.error });
      }

      const headers = { 'Content-Type': 'application/json' };
      const token = webhookToken || process.env.ZALO_WEBHOOK_TOKEN;
      if (token) {
        headers['Authorization'] = `Bearer ${token}`;
      }
      const upstream = await fetchWithTimeout(targetUrl, {
        method: 'POST',
        headers,
        body: JSON.stringify({
          event: 'gas_request_approved',
          groupName: groupName || '',
          message,
          text: message,
          data: data || {}
        })
      });
      const respText = await upstream.text();
      if (!upstream.ok) {
        return res.status(502).json({
          ok: false,
          error: `Webhook trả về lỗi HTTP ${upstream.status}: ${respText.slice(0, 200)}`
        });
      }
      return res.status(200).json({
        ok: true,
        detail: `Đã gửi thành công qua Webhook (HTTP ${upstream.status}).`
      });
    }

    if (mode === 'zalo_oa') {
      const token = oaAccessToken || process.env.ZALO_OA_ACCESS_TOKEN;
      const groupId = oaGroupId || process.env.ZALO_OA_GROUP_ID;
      if (!token || !groupId) {
        return res.status(400).json({
          ok: false,
          error: 'Chưa cấu hình đầy đủ OA Access Token và Group ID.'
        });
      }
      const upstream = await fetchWithTimeout('https://openapi.zalo.me/v3.0/oa/group/message', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          access_token: token
        },
        body: JSON.stringify({
          recipient: { group_id: groupId },
          message: { text: message }
        })
      });
      const json = await upstream.json().catch(() => ({}));
      if (!upstream.ok || (typeof json.error === 'number' && json.error !== 0)) {
        return res.status(502).json({
          ok: false,
          error: `Zalo OA API lỗi: ${json.message || upstream.status}`
        });
      }
      return res.status(200).json({
        ok: true,
        detail: 'Đã gửi tin nhắn qua Zalo OA Group Messaging API.'
      });
    }

    return res.status(400).json({ ok: false, error: `Chế độ không hỗ trợ: ${mode}` });
  } catch (err) {
    if (err && err.name === 'AbortError') {
      return res.status(504).json({ ok: false, error: 'Hết thời gian chờ phản hồi từ máy chủ Zalo/Webhook (10s).' });
    }
    return res.status(500).json({ ok: false, error: err.message || 'Lỗi máy chủ khi gửi Zalo.' });
  }
}
