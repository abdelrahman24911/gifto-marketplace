# Gifto — Infrastructure Reassessment (2026-11-28)

- **Audit date:** 2026-11-28 (evidence gathered ~13:52 UTC / ~15:52 EET)
- **Worktree:** `~/workspace/gifto-reassessment-2026-11-28`, branch `audit/reassessment-2026-11-28`, HEAD `d50b5c0` (`origin/staging`)
- **Baseline:** 2026-11-24 master audit, `GIT_BRANCH_INVENTORY.md` and `CI_CD_AND_DEPLOYMENT.md`. Findings then: no staging, no backup drill, no verifiable production deploy, branch protection Unknown (401), no version marker.
- **Method:** READ-ONLY. `git fetch --prune origin` (fetch only; no file, branch, or ref modified) in `~/workspace/gifto-build`; remote refs re-verified via the unauthenticated public GitHub API for PRs, workflow runs, and branch protection — the same public source the master audit used. No Vercel or Supabase dashboard access exists in this session.

> **Reconciliation (2026-12-04):** staging was established after this audit
> (Supabase `gsrrvxgyvfoathchcolc`, Vercel `gifto-staging`, branch alias; anonymous
> requests return 302 SSO). The "not established" statements in §0 and §4 describe
> the 2026-11-28 state. The backup drill path was also replaced by the encrypted
> `scripts/backup/**` + `scripts/restore/**` pipeline; see §3.6 notes.

## 0. Headline

**The branch picture clarified and the code is CI-green at the tip — but nothing about deployment, staging, monitoring, or backup moved from "not established" to "established".** The integration line is a single linear chain with a clean fast-forward base, but it still has no PR and still carries the two poison WIP commits. Staging gained a branch and nothing else. Monitoring and backup are unchanged: wired in code, not live, never drilled. The deployed commit remains unverifiable because there is still no version marker.

## 1. Branch inventory

### 1.1 Remote branches (after `git fetch --prune origin`, 2026-11-28)

| Remote branch | HEAD | Ahead / behind `origin/main` | Status |
|---|---|---|---|
| `origin/main` | `b369412` — "feat: add occasion carousel, checkout safeguards, and demo docs" (2026-11-23) | 0 / 0 | Baseline. Unchanged since master audit |
| `origin/muse/decision-closure-brevo` | `9788fb7` — "docs: record implementation commit and verification status" (2026-11-24) | **60 ahead / 0 behind** | Holds all current implementation work. **No PR ever** |
| `origin/fix/delivery-coverage-gate` | `1b813d4` — "fix: use Hobby-compatible daily cron schedule" (2026-11-25) | **63 ahead / 0 behind** | Decision-closure line + 3 commits. Latest real code change |
| `origin/staging` | `d50b5c0` — "chore: trigger staging deployment" (2026-11-26) | **64 ahead / 0 behind** | Empty commit on top of `1b813d4`; identical tree. Deployment pointer only (§4) |
| `origin/vercel/install-and-configure-vercel-w-kkvcp9` | `22f3a5b` (2026-11-26) | 64 ahead / 0 behind (+1 analytics commit on `1b813d4`) | **Exact duplicate of the other Vercel branch.** Open PR #2 → `fix/delivery-coverage-gate` |
| `origin/vercel/vercel-web-analytics-integrati-s2zwtp` | `32650aa` (2026-11-26) | 64 ahead / 0 behind (+1 analytics commit on `1b813d4`) | **Exact duplicate.** Open PR #3 → `fix/delivery-coverage-gate` |
| `origin/muse/p0-fixes` | `7848ccd` (2026-11-22) | 0 ahead / 3 behind (ancestor of main) | Merged into main via PR #1 (`b0b2fb1`). Nothing unique left |
| `origin/demo/catalogue-seed` | `473fa27` (2026-11-20) | 1 ahead / 85 behind (diverged) | Demo-only seed tooling; do not merge |
| `origin/audit/phase-2-refunds-orders-seo` | `34f30a6` (2026-11-20) | 0 ahead / 75 behind | Fully contained in main. Historical |
| `origin/preview/search-overflow-security-headers` | `6d6e74a` (2026-11-11) | 0 ahead / 94 behind | Fully contained in main. Historical |
| `origin/sprint-2.1/catalogue-readiness` | `8a6eb4d` (2026-11-18) | 0 ahead / 84 behind | Fully contained in main. Historical |

Total remote branches: **11** (plus `origin/HEAD → origin/main`). Counts verified with `git rev-list --count` and `git merge-base`.

### 1.2 The linear integration chain (verified by ancestry)

```
origin/main b369412
  └─ muse/gifto-autonomous-improvement 17f6002 (LOCAL-ONLY, 45 commits ahead of main)
       └─ origin/muse/decision-closure-brevo 9788fb7 (+15 commits = 60 ahead of main)
            └─ origin/fix/delivery-coverage-gate 1b813d4 (+3 commits = 63 ahead of main)
                 ├─ origin/staging d50b5c0 (+1 EMPTY commit = 64 ahead of main)
                 ├─ origin/vercel/install-and-configure-vercel-w-kkvcp9 22f3a5b (+1 analytics commit)
                 └─ origin/vercel/vercel-web-analytics-integrati-s2zwtp 32650aa (+1 analytics commit)
```

- `git merge-base --is-ancestor origin/muse/decision-closure-brevo origin/fix/delivery-coverage-gate` → yes; the fix line adds exactly 3 commits: `72e7629` (migration 73 coverage gate), `45b2849` (order emails), `1b813d4` (daily cron).
- `git rev-list --count muse/gifto-autonomous-improvement..origin/muse/decision-closure-brevo` = 15, reverse = 0 — the local autonomous branch is a strict ancestor (prefix) of the decision-closure line; no unique work there that is not already on `origin/muse/decision-closure-brevo`.
- `git diff-tree --no-commit-id --name-only -r d50b5c0` is **empty** — the staging commit changes no file.
- Diff size vs main: decision-closure line = 220 files, +18,283/−864; fix line and staging = 227 files, +19,101/−1,370 (identical for both).

### 1.3 The two Vercel analytics branches — exact duplicates

- Identical tree hash `1ded4add5691e3d7c11a386dd0d21b8bd830e869` for both; `git diff` between them is empty.
- Identical change vs common base `1b813d4`: exactly 3 files — `package.json` (+1 line, `@vercel/analytics`), `package-lock.json` (+43 lines), `src/app/layout.tsx` (+2 lines: `import { Analytics }` and `<Analytics />`). Both authored by `vercel[bot]`, ~6 minutes apart (2026-11-26 23:35:41 UTC vs 23:41:31 UTC).
- Two separate open PRs, same target: PR #2 and PR #3, both → `fix/delivery-coverage-gate`, both created 2026-11-26, both CI-green.
- **Not in the worktree:** `d50b5c0` contains no `@vercel/analytics` — the integration exists only on these two branches.
- **Recommendation:** merge at most one of PR #2 / #3 (interchangeable — same tree), close the other as a duplicate. Merging both would produce a conflict or a redundant second commit.

### 1.4 Pull requests — verified via public GitHub API

`GET /repos/abdelrahman24911/gifto-marketplace/pulls?state=all&per_page=20` returned exactly 3 PRs in repo history:

| PR | State | Head → Base | Created | Merged |
|---|---|---|---|---|
| #1 "fix(safety): harden RLS bootstrap, rollback layout, and shell checkouts" | closed (merged) | `muse/p0-fixes @ 7848ccd` → `main` | 2026-11-21 | 2026-11-22 (merge commit `b0b2fb1` — the only `--merges` commit in main's history) |
| #2 "Install and configure Vercel Web Analytics" | **open** | `vercel/install-and-configure-vercel-w-kkvcp9 @ 22f3a5b` → `fix/delivery-coverage-gate` | 2026-11-26 | — |
| #3 "Add Vercel Web Analytics integration" | **open** | `vercel/vercel-web-analytics-integrati-s2zwtp @ 32650aa` → `fix/delivery-coverage-gate` | 2026-11-26 | — |

**The 60-commit decision-closure line still has no PR.** No PR exists for `muse/decision-closure-brevo`, `fix/delivery-coverage-gate`, or `staging`, and no PR has ever targeted `main` except #1. The count is now **60** (was 58 at `54c780b`; the +2 are `4081ec8` and `9788fb7`).

### 1.5 Other branches / unique work

- **`origin/demo/catalogue-seed @ 473fa27`** — 1 unique commit, 85 behind main, merge-base `5aee211` (diverged). Diff vs base is 170 files, +28,620/−244, almost entirely demo seed tooling. Demo-only; must not be merged as-is; now 85 commits stale. No change since the master audit.
- **Local branches in `~/workspace/gifto-build`:** `muse/gifto-autonomous-improvement @ 17f6002` (fully contained in decision-closure line, §1.2); `muse/p0-fixes @ e4586b1` — **3 commits behind** its remote (stale, no unique work); `audit/master-project-audit @ 0986e87` (master-audit docs only); `audit/phase-2-refunds-orders-seo @ 34f30a6` (in sync); `audit/reassessment-2026-11-28 @ d50b5c0` (this reassessment; tracks `origin/staging`).
- **`codex/logistics-wip @ b71aa11` — UNVERIFIABLE from here.** No ref matching `codex/*` or `*logistics*` exists in `~/workspace/gifto-build` or the worktree. Only in-repo doc references (`docs/AGENT_WIP_INVENTORY.md:18,25`; `docs/GIT_BRANCH_INVENTORY.md:59`). Its degradation *content* now exists in verifiable form as committed `dc5a59e` inside the decision-closure line.

### 1.6 Latest stable + best integration baseline

- **Latest stable implementation: `origin/staging @ d50b5c0`, equivalently `origin/fix/delivery-coverage-gate @ 1b813d4` (identical tree).** CI green on both heads. Contains everything: the 60-commit decision-closure line plus the delivery-coverage fix (migration 73), order emails, and the Hobby daily cron. The Vercel branches add only analytics.
- **`main` is NOT the best integration baseline.** It is 64 commits behind the tip, last touched 2026-11-23, and every current line descends from it without having been merged back. The de facto integration line is `origin/muse/decision-closure-brevo` → `origin/fix/delivery-coverage-gate`, whose merge-base is exactly the main tip (`b369412`), so it remains a clean fast-forward candidate — but see the caveat.
- **Caveat (carried from the master audit, still true at `9788fb7`):** the line contains two WIP-preservation commits that must be scrutinised before any merge — `a876e85` (migration-36 LEGACY backfill; already executed on hosted, making C1 dead) and `dc5a59e` (hosted-schema degradation). The correct integration baseline is the decision-closure line **after** the `dc5a59e` extraction and the owner/finance decision D-11 — not the line as-is, and not stale `main`. No commit since `54c780b` has touched either issue. Note: `4081ec8` reverts `dc5a59e`'s *effects* on the two named surfaces (see CURRENT_STATE_AUDIT.md §0), but the commit remains in history.
- **Doc staleness in-repo:** the worktree's own `docs/GIT_BRANCH_INVENTORY.md` is the 2026-11-24 master-audit version (HEAD `54c780b`); its table still lists decision-closure at `54c780b`, 58 ahead, "no PR ever", and does not mention `fix/delivery-coverage-gate`, `staging`, or either Vercel branch. The counts in this report supersede it.

## 2. CI/CD

### 2.1 The workflow — one file, three jobs, unchanged since the master audit

`.github/workflows/ci.yml` ("CI") is the **only** workflow in the repo. Triggers: push to any branch (`branches: ["**"]`, ci.yml:18) and any PR (ci.yml:19). `permissions: contents: read`. **No secrets are used anywhere in the workflow** (no `secrets.*` reference). Node 24 (`setup-node@v4`, ci.yml:32,64).

| Job | Steps (file:line) | What it proves |
|---|---|---|
| `app` — "app (lint, typecheck, test, build)" (ci.yml:26) | `npm ci` (:34) → `npm run lint` (:35) → `npm run typecheck` (:36) → `npm run check:i18n` (:42) → `npm run test` (:43, Vitest) → `npm run build` (:44, only `NEXT_PUBLIC_SITE_URL=http://localhost:3000`) | Lint, types, i18n key parity, unit tests, production build. No database, no Supabase credentials at build time |
| `security-headers` — "security headers (Playwright)" (ci.yml:51) | `npm ci` (:66) → `npx playwright install --with-deps chromium` (:67) → `npm run build` (:68) → `npm run test:e2e:security` (:69) | The Playwright security-header contract only, against a production build with a loopback Supabase stub (`tests/supabase-stub.mjs`, port 54329). **The only Playwright lane in CI** |
| `rls` — "rls (all SQL suites on disposable Postgres)" (ci.yml:71) | Disposable `public.ecr.aws/supabase/postgres:17.11.0.003` service container (:77) → wait for auth roles → create `gifto_rls_test` → `bash scripts/run-rls-suites.sh` (:115) | All RLS suites on disposable Postgres, never a hosted project |

`check:i18n` wiring — still resolved, still in place: ci.yml:42 runs `npm run check:i18n`; `63a27e3` is an ancestor of HEAD.

Counts drift note: the worktree's `docs/CI_CD_AND_DEPLOYMENT.md` (2026-11-24) says "18 suites, 71 migrations". The worktree now has **73 migrations** and **20 `*_test.sql` files in `supabase/tests/`** (incl. new `rls_delivery_coverage_test.sql` and `rls_vendor_invitations_test.sql`). The workflow applies whatever migrations/suites exist, so this is doc drift, not a CI gap.

### 2.2 What is NOT in CI (unchanged — all re-verified)

- **Full Playwright E2E lanes do not run.** `package.json` defines `test:e2e` (default), `test:e2e:admin`, `test:e2e:live`, `test:e2e:guard` — none referenced in `ci.yml`; only `test:e2e:security` (ci.yml:69) runs.
- **node:test suites are not wired into CI.** `scripts/check-deployment-preflight.test.mjs` and `scripts/demo-target-guard.test.mjs` both `import { test } from "node:test"`, and `package.json` contains **no** script that runs them (no `node --test` script exists).
- **`preflight:deploy` is manual** (`package.json` → `node scripts/check-deployment-preflight.mjs`; needs a hosted service key; not a CI step).
- **Concurrency runners and C1 rehearsal are scripts only** (no CI step; the C1 rehearsal is in any case dead on hosted).
- **Migration lint / hosted-state drift check — none exists anywhere** in the repo. Nothing in CI compares repo migrations against the hosted project.
- **Secret scanning, dependency scanning (`npm audit`), SAST — none wired.** No `.github/dependabot.yml` exists; no audit/scan step exists in `ci.yml`.
- **Backup drill — never run anywhere** (see §3.5); not a CI job.

### 2.3 Latest run status — verified via public GitHub API (unauthenticated)

`GET /repos/abdelrahman24911/gifto-marketplace/actions/runs?per_page=12` (2026-11-28). The 12 most recent runs:

| Run | Branch @ SHA | Event | Conclusion | Created (UTC) |
|---|---|---|---|---|
| 45912425778 | `vercel/vercel-web-analytics-integrati-s2zwtp @ 32650aa` | pull_request (PR #3) | **success** | 2026-11-26 23:41:36 |
| 45912422350 | same head | push | **success** | 2026-11-26 23:41:34 |
| 45911869981 | `vercel/install-and-configure-vercel-w-kkvcp9 @ 22f3a5b` | pull_request (PR #2) | **success** | 2026-11-26 23:35:46 |
| 45911866429 | same head | push | **success** | 2026-11-26 23:35:43 |
| 45728430342 | `staging @ d50b5c0` | push | **success** (all 3 jobs) | 2026-11-26 00:23:50 |
| 45727944879 | `staging @ 1b813d4` | push | **success** | 2026-11-26 00:19:46 |
| 45512052458 | `fix/delivery-coverage-gate @ 1b813d4` | push | **success** | 2026-11-24 23:41:16 |
| 45510602626 | `fix/delivery-coverage-gate @ 45b2849` | push | **failure** — `rls` job failed; `app` and `security-headers` passed | 2026-11-24 23:30:58 |
| 45471464123 | `muse/decision-closure-brevo @ 9788fb7` | push | **success** | 2026-11-24 19:33:27 |
| 45471172119 | `muse/decision-closure-brevo @ 4081ec8` | push | **success** | 2026-11-24 19:31:48 |
| 45284623044 | `muse/decision-closure-brevo @ 54c780b` | push | **success** | 2026-11-23 22:58:18 |
| 45089488965 | `main @ b369412` | push | **success** | 2026-11-23 00:33:40 |

Notes:

- **Latest run overall is green** (45912425778, PR #3 head, 2026-11-26). Every run in the window is green except `45510602626` (`fix @ 45b2849`, `rls` job only, 2026-11-24); the next push on the same branch went green. Root cause not investigated (job logs not pulled; one-off failure on a superseded commit).
- **Branch protection — still Unknown (401).** `GET /repos/.../branches/main/protection` unauthenticated returns HTTP **401**, exactly as in the master audit. Whether required checks, required reviews, or force-push blocks exist cannot be verified without owner auth. Only circumstantial evidence: PR #1 was merged by the owner himself (2026-11-22). Unchanged since 2026-11-24.

## 3. Infrastructure

### 3.1 Deployment config — Vercel, dashboard-managed, almost nothing in the repo

- **`vercel.json` contains only the cron:**
  ```json
  { "crons": [{ "path": "/api/cron/mail-outbox", "schedule": "0 3 * * *" }] }
  ```
  All build/deploy configuration lives in the Vercel dashboard; there is no deployment configuration in the repo to audit.
- **Cron change (the one infra change since the master audit):** commit `1b813d4` (2026-11-25) changed the mail-outbox cron from `*/5 * * * *` to `0 3 * * *` (daily, 03:00). Rationale in the commit message: Vercel Hobby-plan cron limits. Consequence: outbox retries run at most once a day from Vercel Cron instead of every 5 minutes; the admin manual retry button is the only faster path. **Doc drift:** `.env.example:42` still says "Vercel Cron calls /api/cron/mail-outbox every 5 minutes" — stale since `1b813d4`.
- **Cron route:** `src/app/api/cron/mail-outbox/route.ts` — `CRON_SECRET` fail-closed: missing secret → 503 (route.ts:51), wrong secret → 401. Per-cycle caps: at most `MAIL_OUTBOX_MAX_ATTEMPTS` (5) sends per retry cycle, `processMailOutbox({ limit: 25 })` (route.ts:61); failed rows stay queued until an admin requeues them (capped at `MAIL_OUTBOX_MAX_REQUEUES`, migration 65).
- **Production deploy state — still UNKNOWN.** No version marker exists: `package.json` version is `0.1.0` (no build/commit marker), and no `/api/version` endpoint, footer build id, or commit SHA is emitted by the app (verified by grep for `APP_VERSION|GIT_SHA|commit.*sha` in `src/lib/environment.ts` and `src/app/layout.tsx` — no hits). `gifto-marketplace.vercel.app` returning HTTP 200 does not identify the deployed commit. Without Vercel access, the deployed commit cannot be verified from here. **Unchanged since the master audit and remains open.**

### 3.2 Environment separation — `GIFTO_ENVIRONMENT` (code-verified)

- **Parsing:** `src/lib/environment.ts:25-32` defines `GIFTO_ENVIRONMENTS = ["production", "staging", "demo", "development"]`; `parseEnvironment()` (environment.ts:41-48) is case/whitespace-insensitive, returns null for unknown values; `getEnvironment()` (environment.ts:59-70) defaults unset/blank to `"development"` and **throws** on an unknown value. Unit tests exist (`src/lib/environment.test.ts`).
- **Load-bearing, not decorative:** demo scripts refuse to run unless the value is `"demo"`; the mail module refuses to send real email from a demo environment; the root layout shows a banner on demo and staging. The deployment preflight (`scripts/check-deployment-preflight.mjs:112-135`) fails on unknown values and warns when the variable is unset.
- **`.env.example`** documents variable names only. It lists Supabase keys, Sentry DSNs, Brevo SMTP vars, `CRON_SECRET`, `NEXT_PUBLIC_SITE_URL`, `GIFTO_ENVIRONMENT=development` (default), `GIFTO_DEMO_ALLOW_EMAIL=false`, and `GIFTO_DEMO_ALLOW_PRODUCTION_PROJECT=false` (with `GIFTO_PRODUCTION_PROJECT_REFS` already containing the production project ref `hqusykdyjpruysxezsrn` — a project ref, not a secret). Actual values in any deployed environment are **not in the repo and were not read**; whether Vercel has the Brevo SMTP vars, the correct `GIFTO_ENVIRONMENT`, or `CRON_SECRET` set for production or staging is **unverifiable from here**.
- **Demo/staging/production separation in code is sound; separation in deployment is unverified.** The code gates exist; no evidence exists that separate hosted targets exist to be gated.

### 3.3 Email — Brevo SMTP (code-verified; live state per prior verification, not re-verified here)

- **Verifier:** `scripts/verify-brevo-smtp.mjs`, wired as `npm run mail:verify`; `--check-only` validates host/port/TLS pairing, sender, login/key presence, and the demo guard without connecting; real sends via `npm run mail:verify -- --to=<recipient>`. Secrets are sanitised from log output (verify-brevo-smtp.mjs:195).
- **Documented working config:** host `smtp-relay.brevo.com`, port 587, `SMTP_SECURE=false`, Brevo SMTP login + SMTP key (distinct from the API key), verified sender as `MAIL_FROM`. Minor drift: `.env.example` still shows `SMTP_TIMEOUT_MS=5000` while the verifier defaults to 10000.
- **Live status:** Brevo verified live locally 2026-11-24 with a real send — taken as given from the prior record, not re-verified in this read-only pass (no email was sent here). Whether the same vars are set in Vercel for the deployed app remains **open and unverifiable from the repo** (needs the owner's explicit go-ahead). The password-reset path (Supabase Auth SMTP vs Gifto's own mail module) is a product finding; the deployment dependency is that with no SMTP values in Vercel, the deployed app's mail module logs sends as skipped.

### 3.4 Domain readiness

- **No domain decision is recorded anywhere in the repo.** A grep for `getgifto|giftoegypt|custom domain` across `docs/`, `README.md`, and `src/` returns no domain names (only unrelated `getGiftOptions*` identifiers). The two candidate domains (`getgifto.com` / `giftoegypt.com`) appear in no repo file. Per the task instruction, no pick is made or re-made here — recorded state: **pending pick, not recorded in the repo.**
- The only production URL referenced in repo docs is `https://gifto-marketplace.vercel.app` (`docs/monitoring/UPTIME_ROBOT.md`, `docs/HOSTED_STATE.md`). No custom-domain configuration exists in the repo (there is nothing to configure in-repo; a custom domain is a Vercel-dashboard action), and no staging URL exists anywhere in the repo (§4).

### 3.5 Monitoring — wired, not live (unchanged since the master audit)

- **Sentry:** SDK wired in all three config files — `sentry.client.config.ts` (`NEXT_PUBLIC_SENTRY_DSN`), `sentry.server.config.ts` and `sentry.edge.config.ts` (`SENTRY_DSN`) — each guarded by `if (dsn) { Sentry.init(...) }`, `tracesSampleRate: 0.1`. **No DSN is set in the repo** (none can be — DSNs live in env only, per the recorded owner decision). Whether a DSN is set in Vercel is unverifiable from here; the SDK is a no-op without one.
  - **Staleness flag:** `sentry.server.config.ts:4-5` still says "owner approval is still pending, and no DSN is set, so nothing is live", while the curated memory records the owner decision of 2026-11-20 21:50 EET as "monitoring Sentry + UptimeRobot APPROVED". The code comment is stale relative to the recorded decision — but approval is not the same as a live DSN or a created project, and neither is verifiable from the repo. Net status: **approved (per record), not verifiably live.**
- **UptimeRobot:** `docs/monitoring/UPTIME_ROBOT.md` (28 lines) states "CONFIG DEFINED, NOT YET CREATED — no UptimeRobot account or monitor has been created in this session, and no API key exists in the repo", with two monitors to create (production homepage + health, both `https://gifto-marketplace.vercel.app/`, 5-minute interval, free tier, alert contact "not yet supplied"). It also says "Do not monitor a staging URL until staging exists (P0-01: staging is OPEN / does not exist)". **No monitor or alert has ever fired; nothing has changed since the master audit.**
- Net: monitoring remains a **code-side definition with no live component verifiable from here**.

### 3.6 Backup / restore / DR — procedure exists, drill never run (unchanged)

- **Legacy drill script retired (2026-12-04):** `scripts/backup-drill.sh` now exits 2 pending rehearsal-guard integration. The current path is `scripts/backup/run-production-backup.ps1` plus `scripts/restore/run-restore-test.ps1`, documented in `docs/BACKUP_AND_RESTORE.md`; it verifies hashes, table counts, and foreign keys against backup metadata in a disposable `postgres:17` container.
- **Drill status: never run.** `docs/CI_CD_AND_DEPLOYMENT.md:70`: "the script exists … but the drill has never run and hosted backup state is Unknown." `docs/HOSTED_STATE.md:79`: Backup drill = BLOCKED (P0-02), "No backup dump or dashboard backup access was available in this session … so no restore was performed."
- **Hosted backup/PITR state: claimed On, UNVERIFIED.** `docs/HOSTED_STATE.md:73-74`: "Backups (Supabase) | On, with a known retention window | UNVERIFIED" and "PITR (point-in-time recovery) | On | UNVERIFIED". No dashboard access exists in this session either, so this cannot be confirmed or denied here.
- **DR documentation:** the only rollback/DR procedure is `docs/DEPLOYMENT_PREFLIGHT_AND_STAGING_REHEARSAL.md` Phase 4 (rehearse rollback only on disposable Postgres or staging, never production; migration 30 cannot be rolled back — a plan crossing 30 must stop and use a forward fix or restore from backup) and Phase 5's production gate ("Production backup/PITR must be confirmed"). There is no separate DR runbook, no RTO/RPO, and no recorded restore test. The rehearsal doc itself is **range-stale**: titled "Migrations 28-66", Phase 2 says "Apply 28-66", Phase 0 says "the 17 SQL suites" — the repo now has migrations through 73 and 20 RLS test files. Its open-blockers list is also stale ("Hosted migration 39 is absent" — migrations 28–71 have since been applied on hosted per the master audit; "No staging Supabase project exists yet" — still true as far as any evidence here shows, §4).
- Net: backup/DR is **unchanged since the master audit — procedure on paper, zero verified execution**.

## 4. Staging assessment

### 4.1 What `origin/staging` actually is

- A branch at `d50b5c0` ("chore: trigger staging deployment", 2026-11-26 02:23:41 +0200, author `abdelrahman24911`), whose **only** commit on top of `1b813d4` is **empty** (`git diff-tree` returns no files; `git show --stat` shows no changes). Its parent is the tip of `fix/delivery-coverage-gate`, and its tree is byte-identical to that branch's tree.
- Its only discernible function is to trigger a deployment — i.e. it is a **deployment pointer**: pushing a branch named `staging` (or pushing any new commit to it) is the mechanism by which the owner expects a Vercel deployment to happen. It carries no staging configuration: no env file, no `vercel.json` change, no Supabase project reference, no staging URL, no `GIFTO_ENVIRONMENT=staging` setting in the repo (the only `GIFTO_ENVIRONMENT` value in `.env.example` is the `development` default).
- CI proves the code at the tip is good, not that staging exists: run 45728430342 on `staging @ d50b5c0` is `success` with all three jobs green (§2.3). A green CI run on a branch named `staging` is not a staging deployment.

### 4.2 What staging is supposed to be (docs) vs reality

The plan is documented in `docs/DEPLOYMENT_PREFLIGHT_AND_STAGING_REHEARSAL.md` (186 lines, Phase 0–5): owner creates a **separate Supabase staging project** and a **staging Vercel environment** that must not share the production project ref, database, bucket, SMTP recipients, or secrets (rehearsal doc:132); set staging env names; confirm no staging process can send real customer email; rehearse the migration chain (starting at migration 27, then 28–66 in order — now stale to 73); run the smoke matrix (Phase 3); rehearse rollback (Phase 4); then a production gate with two-person review (Phase 5).

**Reality, from every source available to this audit:**

| Staging element | Evidence | Status |
|---|---|---|
| `origin/staging` branch | `d50b5c0`, empty trigger commit | **Exists** (2026-11-26) |
| Staging Supabase project | `docs/HOSTED_STATE.md:75` — "OPEN — does not exist as far as this session can establish"; no project ref in repo or README | **Not established** |
| Staging Vercel environment | `docs/HOSTED_STATE.md:76` — same OPEN status; no Vercel access in this session | **Not established** |
| Staging URL | No staging URL in any repo file (§3.4) | **None known** |
| Staging env vars (`GIFTO_ENVIRONMENT=staging`, staging Supabase keys, staging SMTP) | Not in repo (and must not be); no dashboard access to check | **Unverifiable** |
| Migration rehearsal on staging | Rehearsal doc Phase 2 never executed (no staging target to run it on) | **Never run** |
| Smoke matrix on staging | Phase 3 never executed | **Never run** |
| Rollback rehearsal | Phase 4 never executed | **Never run** |

The `HOSTED_STATE.md` rows (dated 2026-11-20) are the last recorded assessment and nothing since contradicts them: the staging branch's existence does not change them, because a branch is not an environment.

### 4.3 Verdict

**Staging is still not established by any verifiable evidence — unchanged since the master audit.** What changed is narrow and real but insufficient: a branch named `staging` now exists and its tip is CI-green, which means the *code* intended for staging is ready to deploy. What has not changed: there is no verifiable staging deployment anywhere. **No Vercel access exists in this session, so no deployment of `origin/staging` (or of any branch) can be verified — this is stated explicitly, not inferred.** The next step is not another commit; it is the owner-side action the rehearsal doc already specifies (create the separate Supabase staging project + staging Vercel environment, point it at the `staging` branch, set `GIFTO_ENVIRONMENT=staging` there), followed by a verifiable smoke run. Until a staging URL returns a response that identifies its commit, "staging" remains a branch name. **Superseded 2026-12-04:** the separate Supabase and Vercel projects now exist and the branch alias is protected; see `STAGING_SETUP_REPORT.md` and `HOSTED_STATE.md`.

## 5. Migrations — repo vs hosted (summary; detail in CURRENT_STATE_AUDIT.md §1.3)

- Repo: **73 migrations** (72 vendor invitations, 73 delivery-coverage gate). Rollbacks: 57 files; missing for 01–13, 19, 27, 30 (30 forward-only by design, owner-approved D-10; other 15 gaps pre-existing). Rollbacks for 53/54 named `*.rollback.sql` (dot) instead of `*_rollback.sql` (pre-existing inconsistency).
- Hosted: **71/71 applied (versions 1–71)**. Migrations 72 and 73 NOT applied.
- New migrations reviewed sound: 72 (race-safe, idempotent replay, membership-only-on-acceptance; minor: expired rows never transition to `'expired'` status; rollback drops functions+table, deliberately keeps accepted memberships). 73 (redefinition matches TS mirror; rollback restores migration-37 body verbatim; cosmetic gap: added comment survives rollback). No migration 1–71 file edited in place after the master audit.
- **Zero real schema drift** vs migrations 1–71 (40 base tables + `public_vendors` view, 403 columns, 136 indexes, 49 triggers, 11 enums/38 labels, 120 policies, RLS on all 40 tables — all match the master audit exactly).

## 6. What could NOT be verified (and why)

1. Whether `origin/staging` (or any branch) is actually deployed anywhere — no Vercel access; no version marker in the app. A branch push is not evidence of a deployment.
2. The production deployed commit — same reason.
3. Branch protection on `main` (or any branch) — GitHub endpoint returns HTTP **401** unauthenticated (re-verified 2026-11-28). Requires owner auth.
4. Hosted Supabase state (migrations applied beyond the ledger read, backup/PITR on, staging project existence, Auth settings) — no Supabase dashboard access; `docs/HOSTED_STATE.md:73-76` marks backups/PITR "UNVERIFIED" and staging "OPEN".
5. Environment variable values in any deployed environment (Vercel production/staging: Brevo SMTP vars, `CRON_SECRET`, `GIFTO_ENVIRONMENT`, Sentry DSNs, Supabase keys) — env-only by design, not in the repo, not read.
6. Whether Sentry or UptimeRobot is live — Sentry needs a DSN set in Vercel; UptimeRobot needs an account + monitors created in its dashboard. No alert has ever fired.
7. Whether a full restore works — the legacy `scripts/backup-drill.sh` is retired (exits 2); `scripts/backup/**` + `scripts/restore/**` now have a recorded local public-schema/data restore test, but auth+storage and hosted PITR remain unverified.
8. `codex/logistics-wip @ b71aa11` contents — local-only on the owner's machine; no ref exists in any checkout available here.
9. Root cause of the single failed CI run (`45510602626`, `rls` job on `fix @ 45b2849`, 2026-11-24) — job logs not pulled; branch went green on the next push. Treated as non-persistent, not diagnosed.
10. Playwright lane test counts (default 51 / admin 57 from the master audit) were not re-counted; only the wiring fact (absent from CI) was re-verified. Likewise the "13 node:test suites" count was not re-counted.
11. Live email behaviour — no email was sent in this read-only pass. Brevo's local live verification (2026-11-24) is taken from the prior record.

## 7. Changes since the master audit (2026-11-24 → 2026-11-28) — at a glance

| Item | 2026-11-24 | 2026-11-28 |
|---|---|---|
| `origin/main` | `b369412` | `b369412` — unchanged |
| Decision-closure line | `54c780b`, 58 ahead, no PR | `9788fb7`, **60 ahead, still no PR** (+`4081ec8`, +`9788fb7` docs) |
| Fix line | did not exist | `fix/delivery-coverage-gate @ 1b813d4`, 63 ahead (migration 73, order emails, daily cron) |
| Staging branch | did not exist | `staging @ d50b5c0`, empty trigger commit, CI green — **not a verified environment** |
| Vercel branches | did not exist | Two branches, **identical trees**, open PRs #2 and #3 → `fix/delivery-coverage-gate` |
| Migrations | 71 | **73** (72 invitations, 73 coverage gate) |
| RLS test files | 18 suites | **20 `*_test.sql`** in `supabase/tests/` |
| `vercel.json` cron | `*/5 * * * *` | **`0 3 * * *`** daily (Hobby limit, `1b813d4`) |
| CI shape | 1 workflow, 3 jobs | **Unchanged** |
| Latest CI run | 45284623044 on `54c780b`, green | **45912425778 on `32650aa` (PR #3), green**; staging tip green; one transient `rls` failure on `45b2849` |
| Branch protection | Unknown (401) | **Unknown (401)** — unchanged |
| Version marker / deployed commit | None / unverifiable | **None / unverifiable** — unchanged |
| Staging environment | Does not exist | **Not established by any verifiable evidence** — branch only |
| Sentry / UptimeRobot | SDK wired, DSN unset / monitors not created | **Unchanged** (code comment re approval now stale vs recorded 2026-11-20 approval) |
| Backup drill | Script exists, never run; hosted state Unknown | **Unchanged** |
| Domain | (not in master-audit scope excerpt) | No domain recorded in repo; pick pending, not made here |
| `codex/logistics-wip` | Local-only, unverifiable | **Unverifiable** — no ref in any checkout here |
