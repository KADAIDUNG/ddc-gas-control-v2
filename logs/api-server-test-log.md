# API, Server & Shared-Store Test Execution Log

- **Project:** `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2`
- **Tester:** `api-tester`
- **Timestamp (UTC):** `2026-12-22T03:18:00Z`
- **Environment:** Windows PowerShell 5.1 (sandboxed), `server.ps1` bound to port `8095` via `Start-Job`
- **Scope:**
  - Live automated HTTP & raw TCP tests against `server.ps1` (29 test cases)
  - Live PowerShell 5.1 `Invoke-WebRequest` header compatibility verification
  - Line-by-line code & security audit of `server.ps1`, `api/zalo-notify.js`, `shared/store.js`, and `vercel.json`

---

## 1. Automated Test Summary

| Category | Passed | Failed | Total |
| :--- | :---: | :---: | :---: |
| Static Routes & Security (`T01`–`T12`) | 8 | 4 | 12 |
| `/api/store` Endpoints (`T13`–`T20`) | 4 | 4 | 8 |
| `/api/zalo-notify` Endpoints (`T21`–`T29`) | 5 | 4 | 9 |
| **Total** | **17** | **12** | **29** |

> Note: `data/db.json` did not exist prior to testing and was cleaned up automatically in the test script's `finally{}` block. No product source files were modified.

---

## 2. Detailed Test Execution Log

### A. Static Routes & Path Traversal Security (`T01`–`T12`)

| ID | Test Case | Expected | Actual | Result |
| :--- | :--- | :--- | :--- | :---: |
| `T01` | `GET /` | `200 text/html` containing `<html` | `200 text/html; charset=utf-8` (7409 chars) | **PASS** |
| `T02` | `GET /de-nghi/` | `200 text/html` | `200 text/html; charset=utf-8` (8527 chars) | **PASS** |
| `T03` | `GET /de-nghi` (no trailing slash) | `200 text/html` | `200 text/html; charset=utf-8` (8527 chars) | **PASS** |
| `T04` | `GET /quan-ly/` | `200 text/html` | `200 text/html; charset=utf-8` (22720 chars) | **PASS** |
| `T05` | `GET /shared/styles.css` | `200 text/css` | `200 text/css; charset=utf-8` (10469 chars) | **PASS** |
| `T06` | `GET /shared/store.js` | `200 application/javascript` | `200 application/javascript; charset=utf-8` (12576 chars) | **PASS** |
| `T07` | `GET /shared/store.js?v=2&ts=12345` | `200 application/javascript` | `200 application/javascript; charset=utf-8` (12576 chars) | **PASS** |
| `T08` | `GET /does-not-exist-404` | `404 Not Found` | `404 404 Not Found` | **PASS** |
| `T09` | `GET /server.ps1` (direct source exposure) | `403` or `404` | `200 application/octet-stream` (9215 bytes, full `server.ps1` source) | **FAIL** |
| `T10` | `GET /../ddc-gas-control-v2/server.ps1` (raw `..` traversal) | `400`/`403`/`404` blocked | `200 OK` (9215 bytes, traversed parent dir and served `server.ps1`) | **FAIL** |
| `T11` | `GET /..%2Fddc-gas-control-v2%2Fserver.ps1` (URL-encoded traversal) | `400`/`403`/`404` blocked | `200 OK` (9215 bytes, traversed via `%2F` and served `server.ps1`) | **FAIL** |
| `T12` | `GET /api/zalo-notify.js` (serverless source exposure) | `403` or `404` | `200 OK` (3532 chars, full source served) | **FAIL** |

### B. `/api/store` Endpoints (`T13`–`T20`)

| ID | Test Case | Expected | Actual | Result |
| :--- | :--- | :--- | :--- | :---: |
| `T13` | `GET /api/store` (no `data/db.json`) | `200 {}` | `200 {}` | **PASS** |
| `T14` | `POST /api/store` (Vietnamese UTF-8: `Khí CO₂ – 40L`, `Nguyễn Văn Hùng`, `📢✅`) | `200 {"ok":true}` | `200 {"ok":true}` | **PASS** |
| `T15` | `GET /api/store` & `data/db.json` UTF-8 roundtrip | Exact UTF-8 preserved in GET & on disk | `Status=200 DiskExists=True Intact=True` | **PASS** |
| `T16` | `GET /data/db.json` (direct DB & secrets exposure) | `403` or `404` | `200 OK` (316 bytes; exposed plaintext `SECRET_OA_TOKEN_123` & `SECRET_WH_TOKEN_456`) | **FAIL** |
| `T17` | `POST /api/store` large payload (23,239 bytes sent in 2KB TCP chunks with 20ms delay) | `200` & exact roundtrip | `POST=200 GET=200 ExactMatch=True (19159 chars)` | **PASS** |
| `T18` | `POST /api/store` malformed JSON (`{not valid json!!!`) | `400 Bad Request` & `db.json` untouched | `200 {"ok":true}` & **`data/db.json` corrupted on disk** | **FAIL** |
| `T19` | `POST /api/store` empty body (`Content-Length: 0`) | `400 Bad Request` | `200 {"ok":true}` & **`data/db.json` wiped to 0 bytes** | **FAIL** |
| `T20` | `DELETE /api/store` (unsupported method) | `405 Method Not Allowed` | `404 404 Not Found` (fell through to static handler) | **FAIL** |

### C. `/api/zalo-notify` Endpoints (`T21`–`T29`)

| ID | Test Case | Expected | Actual | Result |
| :--- | :--- | :--- | :--- | :---: |
| `T21` | `POST /api/zalo-notify` (`mode: "simulate"`) | `200 {"ok":true}` | `200 {"detail":"Che do mo phong.","ok":true}` | **PASS** |
| `T22` | `POST /api/zalo-notify` (`mode: "webhook"`, missing `webhookUrl`) | `400 {"ok":false}` | `400 {"error":"Chua cau hinh Webhook URL cho Bot Zalo.","ok":false}` | **PASS** |
| `T23` | `POST /api/zalo-notify` (`mode: "webhook"`, unreachable URL `http://127.0.0.1:1/unreachable`) | `502 Bad Gateway {"ok":false}` | `502 {"error":"Loi gui Webhook: Unable to connect to the remote server","ok":false}` | **PASS** |
| `T24` | `POST /api/zalo-notify` (`mode: "zalo_oa"`, missing token & groupId) | `400 {"ok":false}` | `400 {"error":"Chua nhap du OA Access Token va Group ID.","ok":false}` | **PASS** |
| `T25` | `POST /api/zalo-notify` (`mode: "zalo_oa"`, missing `oaGroupId`) | `400 {"ok":false}` | `400 {"error":"Chua nhap du OA Access Token va Group ID.","ok":false}` | **PASS** |
| `T26` | `POST /api/zalo-notify` (malformed JSON `{malformed json`) | `400 Bad Request` | `500 {"error":"Invalid object passed in, ':' or '}' expected. (12): {malformed json","ok":false}` | **FAIL** |
| `T27` | `POST /api/zalo-notify` (unknown `mode: "invalid_mode"`) | `400 Bad Request` (parity with `api/zalo-notify.js`) | `200 {"detail":"Che do mo phong.","ok":true}` | **FAIL** |
| `T28` | `POST /api/zalo-notify` (missing `message` field) | `400 Bad Request` (parity with `api/zalo-notify.js`) | `200 {"detail":"Che do mo phong.","ok":true}` | **FAIL** |
| `T29` | `OPTIONS /api/zalo-notify` (CORS preflight) | `200`/`204` with CORS headers | `404 404 Not Found` | **FAIL** |

> **Additional Verification:** Tested `Invoke-WebRequest -Headers @{ "Content-Type" = "application/json; charset=utf-8" }` against a live local mock TCP listener in Windows PowerShell 5.1 — returned `200 OK` cleanly (no header restriction error).

---

## 3. Ranked Bug List

### CRITICAL

#### BUG-01 — Arbitrary File Read via Path Traversal & Exposed Server/Database Secrets
- **Severity:** Critical (Security)
- **File:** `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\server.ps1` (Lines `25`, `200–213`)
- **Description:** The static file handler unescapes the URL path and joins it directly to `$Root` without resolving canonical paths or verifying containment inside `$Root`. It also has no deny-list for server scripts or `data/db.json`. Because `server.ps1` binds to `0.0.0.0` (`[System.Net.IPAddress]::Any`, line 25) on the LAN, any user on the Wi-Fi network can read arbitrary files from the host filesystem as well as plaintext Zalo API credentials stored in `data/db.json`.
- **Reproduction:**
  1. Start `server.ps1 -Port 8095`.
  2. Send raw HTTP request: `GET /..%2Fddc-gas-control-v2%2Fserver.ps1 HTTP/1.1` (or `GET /../ddc-gas-control-v2/server.ps1 HTTP/1.1` or `GET /data/db.json HTTP/1.1`).
- **Expected:** `403 Forbidden` or `404 Not Found`.
- **Actual:** `200 OK` returning full contents of `server.ps1`, `api/zalo-notify.js`, and `data/db.json` (including `oaAccessToken` and `webhookToken`).
- **Fix Guidance:** Resolve `$ResolvedFull = [System.IO.Path]::GetFullPath($FullPath)` and `$ResolvedRoot = [System.IO.Path]::GetFullPath($Root)` and reject any path not starting with `$ResolvedRoot + "\"`. Explicitly block `/data/`, `/api/`, `server.ps1`, `ChayUngDung.bat`, and `vercel.json` (or only allowlist `index.html`, `/de-nghi/`, `/quan-ly/`, `/shared/`).

#### BUG-02 — Unvalidated `POST /api/store` Corrupts or Wipes `data/db.json` (Non-Atomic Write)
- **Severity:** Critical (Data Integrity)
- **File:** `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\server.ps1` (Lines `134–139`)
- **Description:** `POST /api/store` writes `$BodyStr` directly to `data/db.json` with `[System.IO.File]::WriteAllText` without validating that the body is non-empty, valid JSON, or conforms to the expected schema (`gases`, `requests`, `transactions`). Writes are also non-atomic (no temp file + replace) and have no maximum payload size limit.
- **Reproduction:**
  1. Send `POST /api/store` with body `{not valid json!!!` (or `Content-Length: 0`).
  2. Inspect `data/db.json` and send `GET /api/store`.
- **Expected:** `400 Bad Request` and `data/db.json` remains intact.
- **Actual:** `200 {"ok":true}` and `data/db.json` is overwritten with invalid JSON / 0 bytes, breaking `res.json()` in `shared/store.js:199` for all connected clients.

---

### HIGH

#### BUG-03 — Unauthenticated SSRF & Open Zalo Relay in `/api/zalo-notify`
- **Severity:** High (Security)
- **Files:**
  - `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\server.ps1` (Lines `145–166`)
  - `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\api\zalo-notify.js` (Lines `8`, `37–57`, `71–90`)
- **Description:** Both implementations accept arbitrary client-supplied `webhookUrl` values with zero scheme or host validation (no `https://` requirement, no blocklist for loopback `127.0.0.1`, RFC1918 LAN IPs, or cloud metadata `169.254.169.254`). In `api/zalo-notify.js:8`, `Access-Control-Allow-Origin: *` combined with no authentication allows any external site or caller to trigger notifications using server-side `ZALO_WEBHOOK_URL` / `ZALO_OA_ACCESS_TOKEN` or perform SSRF.
- **Expected:** Require authentication/shared secret, restrict CORS origin, validate `webhookUrl` is `https://` to non-private hosts (or configure webhook URL strictly server-side).
- **Actual:** Any unauthenticated caller can proxy arbitrary POST requests or spam the configured Zalo group.

#### BUG-04 — Lost-Update Race Condition & Stale-Overwrite Risk in `loadDB()` / `saveDB()`
- **Severity:** High (Data Integrity / Concurrency)
- **Files:**
  - `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\shared\store.js` (Lines `195–234`)
  - `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\server.ps1` (Lines `123–140`)
- **Description:** `saveDB()` POSTs the entire DB JSON with no optimistic concurrency token (`version`/`ETag`/`expectedUpdatedAt`). When two users act concurrently (e.g., requester submits in `de-nghi/app.js:203–230` while warehouse approves in `quan-ly/app.js:280`), the second `POST /api/store` silently overwrites and deletes the first user's write. Additionally, `loadDB()` (lines `205–208`) auto-seeds the server whenever `data.gases` or `data.requests` is missing: if `GET /api/store` returns `{}` transiently, a browser with stale `localStorage` will overwrite the server DB.
- **Expected:** Server-side optimistic locking (409 Conflict on stale `updatedAt`/ETag) or action-specific endpoints (`POST /api/requests`, `POST /api/requests/:id/approve`).
- **Actual:** Last-write-wins full-blob overwrite silently drops concurrent updates.

#### BUG-05 — Missing Vercel `/api/store` Endpoint & Missing `package.json` ESM Declaration
- **Severity:** High (Deployment / Architecture)
- **Files:**
  - `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\vercel.json` (Lines `1–4`)
  - `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\api\zalo-notify.js` (Line `7`)
  - `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\shared\store.js` (Lines `4`, `197`, `221`)
- **Description:**
  1. `shared/store.js` documents Vercel API support for `/api/store` & `/api/zalo-notify`, and `vercel.json` is configured for Vercel, but **`api/store.js` does not exist**. On Vercel, all `/api/store` calls fail with 404, breaking multi-device sync completely.
  2. `api/zalo-notify.js` uses ESM (`export default async function handler`), but the repository has **no `package.json`** with `"type": "module"`, risking a runtime `SyntaxError: Unexpected token 'export'` on Vercel Node.js functions.
  3. `vercel.json` sets `"trailingSlash": false`, which redirects `/de-nghi/` to `/de-nghi` and `/quan-ly/` to `/quan-ly`; verify relative links (`app.js`) resolve cleanly under non-trailing-slash URLs.
- **Expected:** Complete Vercel backend parity or explicit documentation that Vercel deployment is frontend+Zalo-only, plus `package.json` with `"type": "module"` (or `.mjs` / CommonJS `module.exports`).

---

### MEDIUM

#### BUG-06 — Zalo OA Logical API Errors Reported as `200 OK` Success in `server.ps1`
- **Severity:** Medium (Functional / Reliability)
- **File:** `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\server.ps1` (Lines `183–188`)
- **Description:** Zalo OA Group Messaging API returns HTTP `200` even on logical failures (e.g., `{"error": -216, "message": "Access token has expired"}`). Unlike `api/zalo-notify.js:91–96` which checks `json.error !== 0`, `server.ps1` never inspects `$Resp.Content` and always returns `200 {"ok":true}`.
- **Expected:** Parse `$Resp.Content | ConvertFrom-Json` and return `502 Bad Gateway` when `error` is non-zero.
- **Actual:** Silently reports delivery success when Zalo OA rejected the message.

#### BUG-07 — `/api/zalo-notify` Validation & Error-Code Parity Bugs (`server.ps1` & `api/zalo-notify.js`)
- **Severity:** Medium (API Contract)
- **Files:**
  - `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\server.ps1` (Lines `143–197`, `218–221`)
  - `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\api\zalo-notify.js` (Lines `21`, `47`, `80`)
- **Description:**
  - `T26`: Malformed JSON to `POST /api/zalo-notify` returns `500 Internal Server Error` leaking PowerShell parser internals instead of `400 Bad Request` (same in `api/zalo-notify.js:21` when `req.body` is a malformed string).
  - `T27`: Unknown `mode` (e.g., `"invalid_mode"`) hits `else` (line 192) and returns `200 {"ok":true,"detail":"Che do mo phong."}` instead of `400 Bad Request` (diverges from `api/zalo-notify.js:104`).
  - `T28`: Missing `message` field returns `200 OK` in `server.ps1` instead of `400 Bad Request` (diverges from `api/zalo-notify.js:33–35`).
  - `api/zalo-notify.js:47,80`: Upstream `fetch()` calls have no timeout (`AbortSignal.timeout`), allowing hung webhooks to stall serverless invocations.

#### BUG-08 — Single-Threaded Blocking Accept Loop, O(N²) Buffering & Missing Chunked Encoding
- **Severity:** Medium (Availability / Performance)
- **File:** `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\server.ps1` (Lines `71–103`, `162`, `184`)
- **Description:** `server.ps1` handles one TCP connection synchronously at a time. A single slow client (`ReceiveTimeout = 5000ms`) or unreachable webhook (`-TimeoutSec 10`) blocks all other LAN clients. Inside the read loop, line 88 calls `$AllBytes = $Mem.ToArray()` on every 8KB chunk ($O(N^2)$ memory copying). Line 95 ignores `Transfer-Encoding: chunked`, treating chunked POST bodies as 0 bytes.

#### BUG-09 — `nextId()` Ignores Prefix, Reuses Deleted IDs & Collides Under Concurrency
- **Severity:** Medium (Data Integrity)
- **File:** `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\shared\store.js` (Lines `236–246`)
- **Description:** `nextId(prefix, list)` extracts trailing digits `/(\d+)$/` from every item in `list` without checking `item.id.startsWith(prefix + '-')`. Because IDs are computed from current array contents on the client, deleting the highest-numbered item causes ID reuse, and two concurrent clients generate duplicate IDs (`DN-003`).

#### BUG-10 — `computeStockOnDate()` Unvalidated Dates, Missing Array Guard & `NaN` Poisoning
- **Severity:** Medium (Calculation / Stability)
- **File:** `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\shared\store.js` (Lines `260–299`)
- **Description:**
  - Line 270 iterates `state.transactions` directly without `(state.transactions || [])`, throwing `TypeError` if `transactions` is missing/null.
  - Lines 272/275/283 compare `tx.date` lexicographically without validating `YYYY-MM-DD`: an empty string `""` satisfies `"" < dateISO` and `"" <= dateISO`, silently folding dateless transactions into `openingFull`/`openingEmpty` and `pendingVouchers`.
  - Lines 262–282 use `Number(tx.fullDelta || 0)`: non-numeric strings (e.g., `"abc"`) evaluate to `NaN` and poison `openingFull`/`closingFull` to `NaN` across all future dates.

#### BUG-11 — `onSync()` Overwrites Previous Listeners & `dispatchZaloNotification()` Masks Errors/Unknown Modes
- **Severity:** Medium (Reliability)
- **File:** `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\shared\store.js` (Lines `338–366`, `372–381`)
- **Description:**
  - Line 374 uses `channel.onmessage = ...` instead of `channel.addEventListener('message', ...)`, silently overwriting any previously registered `onSync` callback.
  - Line 338 only dispatches for `webhook` or `zalo_oa`; any invalid/misspelled `cfg.mode` silently logs `status: 'simulated'`.
  - Line 362 catches fetch exceptions and discards `err.message`, replacing it with a static string that obscures real network/CORS/timeout errors.

---

### LOW

#### BUG-12 — Missing `405 Method Not Allowed` & CORS Preflight on `server.ps1` API Routes
- **Severity:** Low (HTTP Compliance)
- **File:** `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\server.ps1` (Lines `123–197`)
- **Description:** Confirmed by `T20` (`DELETE /api/store`) and `T29` (`OPTIONS /api/zalo-notify`): unsupported methods and CORS preflights fall through to the static file handler and return `404 Not Found` instead of `405` / `200` with CORS headers.

#### BUG-13 — XSS Audit Notes (`shared/store.js` & Consumers)
- **Severity:** Low (Defense-in-Depth)
- **Files:**
  - `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\shared\store.js` (Lines `392`, `403–410`)
  - `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2\quan-ly\app.js` (Lines `226`, `232`)
- **Description:** `DDCStore.escapeHTML()` properly escapes `&`, `<`, `>`, `"`, `'`, and `showToast()` safely assigns `el.textContent = text`. However, `showToast()` interpolates `type` directly into `el.className` without allowlisting, and consumer `quan-ly/app.js` interpolates `r.zaloStatus` (line 226) and `r.status` (line 232) into `innerHTML` without `escapeHTML()` — reachable as stored XSS if an attacker modifies `data/db.json` via unauthenticated `POST /api/store`.


---

## 4. Verification After Fix

- **Verification Timestamp (UTC):** `2026-12-22T03:28:00Z`
- **Verified Against:** `backend-fixer` changes (#11) in `server.ps1`, `api/zalo-notify.js`, `api/store.js`, `shared/store.js`, `package.json`, `vercel.json`
- **Live Automated PowerShell Suite (`server.ps1` on port `8095`):** **34 PASS / 0 FAIL** (34 total; temporary `data/db.json` cleaned up automatically)

| Bug ID | Severity | Verification Method | Result | Notes |
| :--- | :--- | :--- | :---: | :--- |
| **BUG-01** | Critical | Live (`V08`–`V14`) + Code Audit | **PASS** | Raw `..`, URL-encoded `%2F`, `/server.ps1`, `/data/db.json`, `/package.json`, `/logs/*` all return `403`; `/api/zalo-notify.js` returns `404`; canonical `GetFullPath` inside `$ResolvedRootPrefix` + static allowlist enforced. |
| **BUG-02** | Critical | Live (`V18`–`V20`) + Code Audit | **PASS** | Malformed JSON, empty body, and invalid schema all return `400` without touching `data/db.json`; atomic `.tmp.<guid>` write + replace implemented (`Write-DbAtomic`). |
| **BUG-03** | High | Live (`V25`, `V28`–`V30`) + Code Audit | **PASS** | SSRF checks block `127.0.0.1`, `169.254.169.254`, `file://`, private/RFC1918/IPv6 & DNS-resolved private IPs (`400`); CORS restricted (no `*`). |
| **BUG-04** | High | Live (`V17`) + Code Audit | **PASS** | Stale `X-Expected-Revision` returns `409 Conflict` with `serverState`; `shared/store.js` implements merge + retry in `saveDB()`, `mutateDB()`, and safe `X-Expected-Revision: 0` seeding in `loadDB()`. |
| **BUG-05** | High | Code Audit | **PASS** | `package.json` added (`"type": "module"`), `api/store.js` created with schema validation + atomic `/tmp` + `409` concurrency, `vercel.json` updated (`cleanUrls: true`). |
| **BUG-06** | Medium | Code Audit (`server.ps1:536–544`) | **PASS** | Parses Zalo OA response JSON and returns `502 Bad Gateway` when `error !== 0`. |
| **BUG-07** | Medium | Live (`V32`–`V34`) + Code Audit | **PASS** | Malformed JSON, unknown `mode`, and missing `message` all return `400` in both `server.ps1` and `api/zalo-notify.js`; 10s `AbortController` timeout (`504`) added to `api/zalo-notify.js`. |
| **BUG-08** | Medium | Live (`V21`–`V23`) + Code Audit | **PASS** | O(1) `GetBuffer()` view replaces O(N²) `ToArray()`, multi-chunk large payload & `Transfer-Encoding: chunked` pass (`200`), >5MB rejected with `413`, >64KB headers rejected with `431`. |
| **BUG-09** | Medium | Code Audit (`shared/store.js:412–451`) | **PASS** | `nextId()` strictly filters by `^<prefix>-(\d+)$` and persists monotonic counters in memory + `localStorage`. |
| **BUG-10** | Medium | Code Audit (`shared/store.js:33–40,466–512`) | **PASS** | `computeStockOnDate()` guards null/non-array `transactions`, validates `YYYY-MM-DD` dates (`isValidISODate`), and prevents `NaN` poisoning via `safeNum()`. |
| **BUG-11** | Medium | Code Audit (`shared/store.js:532–614`) | **PASS** | `onSync()` uses `addEventListener` (returns unsubscribe); `dispatchZaloNotification()` flags unknown modes as `error` and preserves `err.message`. |
| **BUG-12** | Low | Live (`V24`, `V25`) | **PASS** | `DELETE /api/store` returns `405 Method Not Allowed`; `OPTIONS /api/zalo-notify` returns `204 No Content` with restricted CORS/Allow headers. |
| **BUG-13** | Low | Code Audit (`shared/store.js:11,616–628`) | **PASS** | `showToast()` whitelists `ALLOWED_TOAST_TYPES` (`success`, `error`, `warn`, `zalo`, `info`). (Consumer `quan-ly/app.js` escaping verified PASS by `ui-tester` in #10.) |

### Final Post-Fix Result
- **All 13/13 backend/server/API/store bugs: PASS (0 FAIL)**
- **Live automated `server.ps1` verification suite: 34/34 PASS (0 FAIL)**
- **Temporary `data/db.json`:** Cleaned up.
