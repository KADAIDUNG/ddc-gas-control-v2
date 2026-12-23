# Google Sheets Database Constraints & `Code.gs` Audit Report

- **Timestamp:** 2026-12-22T06:40:00Z
- **Auditor:** `sheets-auditor`
- **Project:** `C:\Users\kietda\.gemini\antigravity\scratch\ddc-gas-control-v2`
- **Target Spreadsheet:** `1Gee9NfCRuGr9aRfWKeBAyZy0XRdgJFv846gtt-vSy8s` (`Bảng tính không có tiêu đề`)
- **Spreadsheet Settings:** `locale: "vi_VN"`, `timeZone: "Etc/GMT-7"`, `autoRecalc: "ON_CHANGE"`
- **Files Audited (read-only):** `google-apps-script/Code.gs`, `shared/store.js`, `quan-ly/app.js`, `de-nghi/app.js`, `data/db.json`, and all 6 live Google Sheets tabs.

---

## Executive Summary

The Google Sheet structure (6 tabs, headers, `K2:K500` strict dropdown validations, and `Data_SoLuong` formula column letters) aligns with `google-apps-script/Code.gs` at the structural level, **but there are 4 Critical (P0), 4 High (P1), 5 Medium (P2), and 2 Low (P3) bugs/constraint gaps** that will cause silent data loss, broken formulas on `vi_VN`, database corruption on chunk boundaries, or credential leaks in production.

---

## Ranked Bug & Constraint Gap List

### P0 — Critical (Data Loss / Broken Core Flows / Security)

#### 1. Manual Edits to `Tồn Đầu Đầy` / `Tồn Đầu Vỏ` (and `DanhMucBoPhan` Notes) Are Silently Wiped on Every `doPost`
- **Where:** `google-apps-script/Code.gs` L82–182 (`syncReadableSheets`), L141–158 (`Data_SoLuong`), L161–167 (`DanhMucBoPhan`), L196–198 (`doGet`); `quan-ly/app.js` (no UI to edit `openingFull`/`openingEmpty`).
- **Live Sheet Evidence:** `_RawState!A1` has `"openingFull":0,"openingEmpty":0` for all 6 gases (`11000579`, `11000581`, `11000582`, `11000584`, `11000588`, `11000589`). `DanhMucBoPhan!C2:C8` contains human-entered notes (`"Tổ hàn sản xuất"`, `"Tổ lắp ráp"`, `"Bộ phận cắt phôi"`, `"Bộ phận cơ điện / bảo trì"`).
- **Failure Mode:**
  1. Because the web app has **no UI** to edit `openingFull` / `openingEmpty`, the warehouse manager's only option is to enter opening balances directly into `Data_SoLuong!H2:I7` in Google Sheets.
  2. `doGet` only reads `_RawState` (never reads `Data_SoLuong`), so the web app never sees those manual edits.
  3. On the very next `doPost` (any request submission or approval), `syncReadableSheets()` runs `shStock.clearContents()` and writes `Number(g.openingFull || 0)` / `Number(g.openingEmpty || 0)` from `_RawState`, **wiping manual opening balances back to `0`**.
  4. Similarly, `Code.gs` L164 writes `[idx + 1, d, '']`, wiping all existing `Ghi Chú` in `DanhMucBoPhan!C2:C8`.
- **Fix:** Either (a) add an "Opening Stock" editor in `quan-ly` and make `_RawState` the sole source of truth (locking `Data_SoLuong` as read-only), or (b) have `Code.gs` read existing `H`/`I` (and `DanhMucBoPhan!C`) before overwriting and merge them into `state.gases`, or preserve user-edited columns.

#### 2. `vi_VN` Locale Formula Separator Mismatch (`,` vs `;`) in `Code.gs` `setValues()`
- **Where:** `google-apps-script/Code.gs` L149, L153, L154, L158.
- **Live Sheet Evidence:**
  - Spreadsheet locale is **`vi_VN`** (comma `,` is decimal separator; semicolon `;` is formula argument separator).
  - Live `Data_SoLuong!F2`, `J2`, `K2` currently use **semicolons** (`;`):
    - `F2`: `=H2+SUMIFS(LichSuCapPhat!$I$2:$I;LichSuCapPhat!$G$2:$G;C2)`
    - `J2`: `=I2+SUMIFS(LichSuCapPhat!$J$2:$J;LichSuCapPhat!$G$2:$G;C2)`
    - `K2`: `=COUNTIFS(LichSuCapPhat!$G$2:$G;C2;LichSuCapPhat!$K$2:$K;"Nợ phiếu")`
- **Failure Mode:** `Code.gs` hardcodes **commas** (`,`) inside formula strings passed to `shStock.getRange(...).setValues(stockRows)`:
  - `=H2+SUMIFS(LichSuCapPhat!$I$2:$I,LichSuCapPhat!$G$2:$G,C2)`
  - In Google Sheets on `vi_VN` (and other comma-decimal locales), formula strings injected via Apps Script that use `,` instead of `;` can fail to parse with `#ERROR!` (Formula parse error). Conversely, **semicolon `;` is accepted as an argument separator across ALL Google Sheets locales** (including both `vi_VN` and `en_US`), or `sep` can be derived from `ss.getSpreadsheetLocale()`.
- **Fix:** Use `;` (or dynamically choose `;` when `ss.getSpreadsheetLocale()` is a comma-decimal locale like `vi_VN`) and write formula columns explicitly or verify with `SpreadsheetApp.flush()`.

#### 3. `_RawState` vs `shared/store.js` Gas Schema Mismatch Causes Production Catalog Wipeout
- **Where:** Live `_RawState!A1` vs `shared/store.js` L126–145 (`createDefaultState`), L341 (`mergeStates`), L404–407 (`loadDB` seed); `quan-ly/app.js` L1078–1087 (`btn-reset-demo`).
- **Live Sheet Evidence:**
  - Live `_RawState` has **6 production gases** with numeric `id`s matching `code` and a `lot` property:
    `11000579` (CO₂ 40L), `11000581` (Gas 45KG), `11000582` (Cụm Oxy 16C-50L), `11000584` (Oxy lỏng 160KG), `11000588` (Oxy 50L), `11000589` (Argon 50L).
  - `shared/store.js` `createDefaultState()` and `data/db.json` have only **2 demo gases** with slug `id`s (`co2-40l`, `gas-45kg`), **no `lot` field**, and demo opening stock (`170/35`, `18/8`).
- **Failure Mode:**
  1. In `store.js` L341 (`mergeStates`), on a revision conflict: `gases: Array.isArray(localState.gases) && localState.gases.length ? localState.gases : (serverState.gases || [])`. A client holding stale localStorage (`co2-40l`, `gas-45kg`) that hits a conflict will **overwrite all 6 production gases on the Sheet** with its 2 demo gases!
  2. Clicking **"Đặt lại dữ liệu mẫu"** (`btn-reset-demo`) while connected to Sheets overwrites the 6 production gases (or merges demo gases with existing transactions whose `gasId`s no longer match).
- **Fix:** Align `createDefaultState()` with the 6-gas schema (including `lot` and numeric `id === code`), and fix `mergeStates()` to merge `gases` by `id` (preferring server catalog over stale local defaults).

#### 4. Formula Injection (CSV/Spreadsheet Injection) via Unsanitized User Inputs
- **Where:** `google-apps-script/Code.gs` L98–105 (`DeNghi`), L120–129 (`LichSuCapPhat`), L143–155 (`Data_SoLuong`), L164 (`DanhMucBoPhan`), L174–178 (`ZaloLogs`).
- **Failure Mode:** User-supplied text fields (`requesterName`, `department`, `note`, `rejectReason`, `unit`, `personName`, `requestVoucherNo`, `issueVoucherNo`, gas `name`/`lot`, `zaloLogs`) are written directly via `setValues()` without escaping leading `=`, `+`, `-`, `@`, `\t`, or `\r`.
  - Because the Web App runs as **`Execute as: Me`** with access **`Anyone`**, any malicious or accidental input starting with `=` (e.g., `=IMPORTXML(...)`, `=IMPORTRANGE(...)`) or `-`/`+` (e.g., note `"- 2 chai vỏ"`) executes as a live formula under the sheet owner's Google account or renders as `#ERROR!` / `#NAME?`.
- **Fix:** Add a `safeCell(v)` helper in `Code.gs` that prefixes any string matching `/^[\s]*[=+\-@\t\r]/` with a leading apostrophe `'` before passing to `setValues()` (applying it to all text columns, excluding the 3 intentional formula cells in `Data_SoLuong`).

---

### P1 — High (Data Corruption / Security / Reliability)

#### 5. `_RawState` Chunking (>45,000 Chars) Can Corrupt JSON via Formula Auto-Parsing
- **Where:** `google-apps-script/Code.gs` L24 (`CHUNK_SIZE = 45000`), L59–70 (`writeRawState`), L41–57 (`readRawState`).
- **Failure Mode:** `writeRawState` splits `JSON.stringify(stateObj)` into 45,000-char substrings and writes them with `setValues(rows)` into `_RawState!A1:A{n}` **without setting Plain Text format (`@`)**. If chunk 2+ starts with `=`, `+`, `-`, or `@` (e.g., inside a Zalo message separator `────`, a negative `fullDelta`, or user note), Google Sheets parses that cell as a formula (`#ERROR!` or evaluated number). On the next `readRawState()`, `JSON.parse(chunks.join(''))` fails and silently returns `null`, causing `doGet` to report `{ ok: true, empty: true, state: {} }` and clients to treat the database as empty.
- **Fix:** Call `sh.getRange(1, 1, rows.length, 1).setNumberFormat('@').setValues(rows)` (or prefix each chunk with a fixed marker like `'C:'` and strip it on read), and never silently return `null` on `JSON.parse` failure (return an explicit `{ ok: false, error: 'Corrupted _RawState' }` so clients never re-seed over a corrupted DB).

#### 6. Unauthenticated `/exec` Endpoint Leaks `zaloConfig` Secrets & Allows Arbitrary DB Overwrites
- **Where:** `google-apps-script/Code.gs` L184–202 (`doGet`), L204–256 (`doPost`); `shared/store.js` L60–67 (`buildShareableUrl`), L234–243 (`zaloConfig`).
- **Failure Mode:**
  1. The `/exec` Web App URL is shared openly in `?sheets=<url>` query strings to every worker's phone.
  2. `doGet` returns the entire `_RawState` JSON — including `zaloConfig.webhookToken` and `zaloConfig.oaAccessToken` in plaintext — to any unauthenticated caller.
  3. `doPost` has no auth token/role check, so anyone with the URL can overwrite/wipe all sheets.
- **Fix:** Strip secret fields (`webhookToken`, `oaAccessToken`) from public `doGet` / worker responses (or store them in `PropertiesService.getScriptProperties()`), and require a lightweight shared API key / role token for write operations (separating worker `create_request` from admin `save`).

#### 7. `expectedRevision` Concurrency Check Can Be Bypassed (and `""` Coerces to `0`)
- **Where:** `google-apps-script/Code.gs` L219–221, L231–238.
- **Code:**
  ```javascript
  var expectedRevision = (parsed && parsed.expectedRevision !== undefined && parsed.expectedRevision !== null)
    ? Number(parsed.expectedRevision)
    : NaN;
  if (!isNaN(expectedRevision) && expectedRevision !== currentRev) { ... }
  ```
- **Failure Mode:**
  1. Sending `expectedRevision: null` or omitting it makes `expectedRevision = NaN`, **completely bypassing optimistic locking** and allowing unconditional overwrite.
  2. Sending `expectedRevision: ""` or `false` coerces via `Number()` to `0`, causing bogus conflict responses when `currentRev > 0` (or accidental match when `currentRev === 0`).
- **Fix:** Require a finite integer `expectedRevision` on all `doPost` calls (reject missing/non-numeric values with `ok: false`), and check `typeof parsed.expectedRevision === 'number' && isFinite(parsed.expectedRevision)`.

#### 8. Non-Atomic Write & `doGet`/`doPost` Race Window Can Leave Sheets Out-of-Sync or Empty
- **Where:** `google-apps-script/Code.gs` L66–68 (`writeRawState`), L107–108, L131–132, L157–158, L228–245 (`doPost`), L196 (`doGet`).
- **Failure Mode:**
  1. `doGet` does **not** acquire `LockService.getScriptLock()`. If `doGet` runs between `sh.clearContents()` (L66) and `sh.getRange(...).setValues(rows)` (L68) of a concurrent `doPost`, `readRawState()` sees an empty sheet and returns `{ ok: true, empty: true, state: {} }`.
  2. `doPost` writes `_RawState` (L243) **before** `syncReadableSheets()` (L244). If `syncReadableSheets()` throws mid-way (e.g., strict data validation failure on `DeNghi!K` or `LichSuCapPhat!K`, or `departments` is not an array), `_RawState` is already committed at `rev + 1` while one or more readable sheets have been cleared by `clearContents()` and left blank.
  3. `SpreadsheetApp.flush()` is never called before `lock.releaseLock()`.
- **Fix:** Use `LockService` (short read lock) or overwrite in-place before clearing trailing rows instead of `clearContents()` first; validate all fields of `incomingState` before writing; call `SpreadsheetApp.flush()` before `lock.releaseLock()`.

---

### P2 — Medium (Constraint Gaps / Edge Cases)

#### 9. `_RawState` Sheet Is Visible (Not Hidden) in the Live Google Sheet
- **Where:** Live sheet `_RawState` (`sheetId: 997444308`, `hidden` not set); `google-apps-script/Code.gs` L32–39 (`getOrCreateSheet`).
- **Failure Mode:** `getOrCreateSheet` only calls `sh.hideSheet()` inside `if (!sh)`. Because `_RawState` already exists and is visible in the live spreadsheet, `Code.gs` will never hide it. Any user can accidentally click `_RawState` and edit/delete `A1`, breaking the database.
- **Fix:** Hide `_RawState` manually in Google Sheets (and/or ensure `if (hideSheet && !sh.isSheetHidden()) sh.hideSheet();` in `getOrCreateSheet`), plus protect `_RawState` against non-owner edits.

#### 10. Strict Data Validation (`K2:K500`) Stops at Row 500
- **Where:** Live sheets `DeNghi!K2:K500` (`strict: true`, `["Chờ duyệt", "Đã duyệt (Đã cấp)", "Từ chối"]`) and `LichSuCapPhat!K2:K500` (`strict: true`, `["Nợ phiếu", "Đã hoàn tất"]`).
- **Evidence:** Verified via `gsheets readonly inspect-cell`: `K500` has validation; `K501` has none.
- **Failure Mode:** Once requests or transactions exceed 499 records, rows `501+` lose dropdown validation. Conversely, if `Code.gs` ever writes an unexpected status string into rows `2:500`, strict validation (`strict: true`) can reject or flag the write mid-`syncReadableSheets()`.
- **Fix:** Extend validation rules to `K2:K` (open-ended) and ensure `Code.gs` maps all statuses defensively to the exact allowed enum values (currently L96–97 and L126 do map all cases to valid strings).

#### 11. `Mã Vật Tư` Auto-Coerced to Number (Breaks Leading-Zero Codes & Type Matching)
- **Where:** Live `Data_SoLuong!C2:C7` (`userEnteredValue.numberValue: 11000579`); `Code.gs` L124, L146.
- **Failure Mode:** `setValues()` auto-parses `"11000579"` into numeric `11000579`. While `SUMIFS`/`COUNTIFS` currently matches when both `Data_SoLuong!C` and `LichSuCapPhat!G` are numbers, any material code with leading zeros (e.g., `"01000579"`) will be stripped to `1000579`, and if either column is formatted as Plain Text (`@`) while the other is Automatic, `SUMIFS`/`COUNTIFS` returns `0` due to number-vs-string mismatch. Also, gases added via `quan-ly/app.js` L1046 have `code: ''` (falling back to `g.id` like `gas-17...`).
- **Fix:** Set Plain Text format (`@`) on `Data_SoLuong!C:C`, `DeNghi!F:F`, and `LichSuCapPhat!G:G` before `setValues()`, and require a unique `code` when adding gases in UI.

#### 12. `isValidStateObj` Does Not Guard Against Empty Catalog or Non-Array `departments`/`zaloLogs`
- **Where:** `google-apps-script/Code.gs` L72–80 (`isValidStateObj`), L163 (`state.departments`), L173 (`state.zaloLogs`).
- **Failure Mode:**
  - `isValidStateObj` accepts `Array.isArray(obj)` if mutated, accepts `gases: []` (wiping catalog), and does not check `Array.isArray(obj.departments)` or `Array.isArray(obj.zaloLogs)`. If `departments` is a non-array truthy value (e.g., string/object), `syncReadableSheets` throws `TypeError: (state.departments || []).forEach is not a function` **after** `_RawState` was already overwritten!
- **Fix:** Validate `!Array.isArray(obj)`, `obj.gases.length > 0`, and check `Array.isArray` on `departments` and `zaloLogs` before `writeRawState()`.

#### 13. Full-Rewrite Architecture & Unbounded History Growth
- **Where:** `google-apps-script/Code.gs` L82–182 (`syncReadableSheets`); `shared/store.js` L345 (`zaloLogs` capped at 60, `requests` and `transactions` unbounded).
- **Failure Mode:** Every single `doPost` serializes the entire database, chunks it, and clears + rewrites all 5 readable sheets. As `requests` and `transactions` grow into the thousands, `doPost` latency will increase, risking `LockService` 15s timeout collisions under multi-worker concurrent submissions.
- **Fix:** For long-term scale, support incremental action endpoints (`append_request`, `approve_request`, `complete_vouchers`) or periodic archiving of completed transactions/requests.

---

### P3 — Low (Cosmetic / Consistency)

#### 14. `Data_SoLuong` Naming & `Phân Loại` Drift Between Live Sheet and `_RawState`
- **Where:** Live `Data_SoLuong!B2:E7` vs `_RawState!A1` vs `Code.gs` L145–148.
- **Details:**
  - Live `Data_SoLuong` has trailing spaces and typo `"Khí C02 "` (zero `0` instead of `O`), `"Khí công nghiệp "`.
  - `_RawState` has `"Khí CO₂ – 40L"` in `name` AND `"40L"` in `lot`, so `Code.gs` will write `"Khí CO₂ – 40L"` in `Tên Vật Tư` AND `"40L"` in `Lô` (minor duplication), and hardcodes `Phân Loại` to `'Khí công nghiệp'`.

#### 15. Spreadsheet Title Is Still `"Bảng tính không có tiêu đề"`
- **Where:** Spreadsheet metadata (`properties.title`).
- **Details:** `quan-ly/app.js` L1122 displays `Đã kết nối Google Sheets "${check.sheetName}" thành công!` — users will see `"Bảng tính không có tiêu đề"` until the file is renamed.

---

## Verification Matrix (Live Sheet vs `Code.gs`)

| Check Item | Live Google Sheet | `Code.gs` | Status |
|---|---|---|---|
| `Data_SoLuong` headers (A–K, 11 cols) | `STT`, `Phân Loại`, `Mã Vật Tư`, `Tên Vật Tư`, `Lô`, `Số Lượng (Đầy)`, `ĐVT`, `Tồn Đầu Đầy`, `Tồn Đầu Vỏ`, `Vỏ Rỗng Hiện Tại`, `Nợ Phiếu` | Exact match (L136–139) | PASS |
| `LichSuCapPhat` headers (A–O, 15 cols) | `Mã GD` … `Ghi Chú` (`G`=Mã Vật Tư, `I`=Chai Đầy, `J`=Vỏ Rỗng, `K`=Chứng Từ) | Exact match (L112–116) | PASS |
| `DeNghi` headers (A–N, 14 cols) | `Mã ĐN` … `Ghi Chú` (`K`=Trạng Thái) | Exact match (L88–92) | PASS |
| `DanhMucBoPhan` headers (A–C, 3 cols) | `STT`, `Tên Bộ Phận`, `Ghi Chú` (C2:C8 populated) | Exact headers (L162), **wipes C2:C8 to `''`** (L164) | FAIL (P0) |
| `ZaloLogs` headers (A–G, 7 cols) | `Mã Log` … `Nội Dung Tin Nhắn` | Exact match (L171) | PASS |
| `Data_SoLuong` formula column letters | `$I$2:$I`, `$G$2:$G`, `$J$2:$J`, `$K$2:$K`, `C{r}`, `H{r}`, `I{r}` | Exact match (L149, L153, L154) | PASS |
| `Data_SoLuong` formula locale (`vi_VN`) | Uses `;` separator | Uses `,` separator (L149, L153, L154) | FAIL (P0) |
| `DeNghi!K2:K500` validation | Strict `ONE_OF_LIST`: `Chờ duyệt`, `Đã duyệt (Đã cấp)`, `Từ chối` | Matches L96–97; no validation > row 500 | WARN (P2) |
| `LichSuCapPhat!K2:K500` validation | Strict `ONE_OF_LIST`: `Nợ phiếu`, `Đã hoàn tất` | Matches L126; no validation > row 500 | WARN (P2) |
| `_RawState` hidden status | **Visible** (`hidden` false) | Only hides on `insertSheet` (L36) | FAIL (P2) |
| `_RawState` vs `store.js` gases | 6 gases, numeric IDs (`11000579`…), `lot`, `0/0` | 2 gases, slug IDs (`co2-40l`, `gas-45kg`), no `lot` | FAIL (P0) |
| Manual edits to `Tồn Đầu Đầy/Vỏ` | Stored in `Data_SoLuong!H2:I7` | Overwritten to `0` from `_RawState` on `doPost` | FAIL (P0) |
| Formula injection protection | N/A | None on any user-supplied field | FAIL (P0) |
| Chunking >45k chars | `CHUNK_SIZE = 45000` | No `@` text format -> formula parse risk on chunk 2+ | FAIL (P1) |
| `LockService` & empty/malformed POST | N/A | `waitLock(15000)` + `finally` release; handles empty/bad JSON; no lock on `doGet`; no `flush()` | WARN (P1) |
| Concurrency `expectedRevision` | N/A | Bypassed when `null`/omitted (`NaN`); `""` coerces to `0` | FAIL (P1) |


---

## Verification After Fix (2026-12-22T06:43:30Z)

- **Verified File:** `google-apps-script/Code.gs` (447 lines, updated by `sheets-fixer` in #23)
- **Result:** **9 / 9 PASS** (all assigned `Code.gs` fixes verified)

| Bug ID | Requirement | Verification Evidence (`Code.gs`) | Status |
|---|---|---|---|
| **P0-1** | Preserve manual `Data_SoLuong!H:I` opening stock & `DanhMucBoPhan!C` notes | `syncOpeningStockFromSheet()` (L132–202) reads `C..I` (`getRange(2, 3, numRows, 7)`), syncs into `state.gases` on `doGet` (L370) and preserves unmodified Sheet edits on `doPost` (L426–428, skipped on `forceReset: true`). `syncReadableSheets()` (L308–332) maps existing `DanhMucBoPhan!B:C` notes by trimmed dept name before rewriting. | **PASS** |
| **P0-2** | `vi_VN` locale-aware formula separator | `getFormulaArgSeparator(ss)` (L52–64) inspects `ss.getSpreadsheetLocale()`, returning `;` for `vi_VN` and other comma-decimal locales, `,` otherwise; applied to `SUMIFS`/`COUNTIFS` in `Data_SoLuong` (L296, L300, L301). | **PASS** |
| **P0-4** | Formula injection protection | `sanitizeSheetCell(val)` (L43–50) prefixes `'` to strings matching `/^[\s]*[=+\-@\t\r]/`; applied across all user-supplied text columns in `DeNghi`, `LichSuCapPhat`, `Data_SoLuong`, `DanhMucBoPhan`, and `ZaloLogs`. | **PASS** |
| **P1-5** | `_RawState` chunking Plain Text & corrupt JSON handling | `writeRawState()` (L93–109) calls `range.setNumberFormat('@')` before `setValues(rows)` and clears only trailing rows in-place; `readRawState()` (L86–90) throws an explicit error on JSON parse failure instead of returning `null`. | **PASS** |
| **P1-7** | Strict `expectedRevision` concurrency check | `parseExpectedRevision()` (L66–73) rejects `undefined`, `null`, booleans, empty/blank strings, `NaN`, negatives, and non-integers; `doPost()` (L407–424) returns `conflict: true` with `currentRevision` & `serverState` on mismatch/missing when `currentRev > 0`, and supports `forceReset: true`. | **PASS** |
| **P1-8** | `doGet` locking & `doPost` flush/atomicity | `doGet()` (L366–378) acquires `LockService.getScriptLock()` (`waitLock(10000)`) with `finally` release; `doPost()` validates before writing and calls `SpreadsheetApp.flush()` (L435) before releasing lock. | **PASS** |
| **P2-9** | Always hide `_RawState` even if pre-existing | `getOrCreateSheet()` (L37–39) executes `if (hideSheet && !sh.isSheetHidden()) sh.hideSheet();` unconditionally after lookup/insert. | **PASS** |
| **P2-11** | Format `Mã Vật Tư` as Plain Text (`@`) | `setNumberFormat('@')` applied before `setValues()` on `DeNghi` col F (L246), `LichSuCapPhat` col G (L278), and `Data_SoLuong` col C (L305). | **PASS** |
| **P2-12** | Strict `isValidStateObj()` payload validation | `isValidStateObj()` (L111–123) enforces `!Array.isArray(obj)`, `gases.length > 0`, `Array.isArray(obj.requests)`, `Array.isArray(obj.transactions)`, `Array.isArray(obj.departments)`, and `Array.isArray(obj.zaloLogs)` before `writeRawState()`. | **PASS** |

*Note: Remaining architectural items from initial audit (P1-6 unauthenticated endpoint/token exposure, P2-10 live Sheet `K2:K500` validation ceiling, P2-13 full-rewrite scale ceiling, P3-14/15 cosmetic naming) were outside the `Code.gs`-only fix scope and remain documented for future hardening.*
