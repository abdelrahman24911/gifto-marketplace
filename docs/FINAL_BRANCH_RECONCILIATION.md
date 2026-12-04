# Gifto - Final Branch Reconciliation

> **2026-12-04 update — current branch state:** the active branch is now
> `fix/checklist-2026-12-04` at the final docs tip (gate commit `b268534`), 0 behind / 83 ahead of `main` including the report commit.
> Migrations 74-77 exist locally and are not applied on hosted; the highest
> applied migration remains 73. The gates and checklist results are in
> `docs/FINAL_CHECKLIST_REPORT_2026-12-04.md`. Sections below describe the older
> `1b813d4` reconciliation base and are retained as history.

- Reconciliation date: 2026-11-25
- Repository: `C:\Users\bodyo\OneDrive\Desktop\gifto-marketplace`
- Current branch: `demo-readiness-stabilization`
- Current HEAD: `1b813d4a1db153e8415781f3a78010ee644497c3`
- Worktree at analysis start: clean; no upstream configured for the current local branch
- Later concurrent changes: Sentry/Next edits appeared outside this review; they were separately reviewed and tested on 2026-12-04 (see section 9 update)
- Production URL: `https://gifto-marketplace.vercel.app`
- Production deployment: `dpl_6AYfEG8QRkEZ5UEgaJuMMfgrEAPh`
- Production source reported by Vercel: `1b813d4a1db153e8415781f3a78010ee644497c3` on `fix/delivery-coverage-gate`
- Method: read-only Git inspection plus live production checks and read-only hosted data probes. No refs, data, settings, or deployments were changed.

This document supersedes `docs/GIT_BRANCH_INVENTORY.md` for current branch state. The older inventory was written at `54c780b` and predates five commits, the current production deployment, and the live checks below.

## 1. Verdict

| Question | Answer |
|---|---|
| What does production run? | `1b813d4` on `fix/delivery-coverage-gate`, not `main`. |
| Is `main` current? | No. `main` is 63 commits behind HEAD. |
| Is the deployed line merged to `main`? | No. No PR or merge was found. Production was deployed directly from the integration branch. |
| Is the current branch the integration base? | Yes. Use `1b813d4` as the base for any approved integration. Do not rebase onto stale `main`. |
| Is there unique work outside this line? | Yes, but only three places: stale audit docs/CI, an optional demo-asset branch, and a stale codex workaround. None should be merged as-is. |
| Are `muse` and `preview` branches needed? | No. They are ancestors of HEAD and contain no unique work. |
| Should `codex/logistics-wip` be merged? | No. It is a stale workaround for a schema condition that no longer exists. |
| Should the local `audit` branch be merged? | No. It is superseded by current CI and docs. |
| Should `demo/catalogue-seed` be merged now? | No. Keep it as a separate, optional demo-asset change and do not import it into hosted. |

## 2. Current production evidence

Verified live on 2026-11-25:

| Check | Result |
|---|---|
| Deployment status | READY |
| Deployment created | 2026-11-25 13:50:32 EET |
| Deployment commit/ref | `1b813d4` / `fix/delivery-coverage-gate` |
| Alias | `https://gifto-marketplace-dmmzl2mcy-abdelrahman-acab.vercel.app` |
| `/` | 200 |
| `/en` | 307 to `/` |
| `/en/shops` | 307 to `/shops` |
| `/login` | 200 |
| `/forgot-password` | 200 |
| `/admin` | 200 to `/login?next=%2Fadmin` (unauthenticated) |
| Security headers | CSP with nonce/strict-dynamic, HSTS, `X-Frame-Options: DENY`, `nosniff`, strict-origin referrer policy, restrictive permissions policy |
| `/manifest.webmanifest` | 404 |
| `/api/cron/mail-outbox` | 503 `Cron is not configured` |
| Storefront catalogue | 4 active shops, all demo |
| Demo-environment banner | Not observed |

The production deployment is verifiable by Vercel metadata, but the running app has no runtime commit/version marker. A live page check cannot independently prove the SHA.

## 3. Live hosted data snapshot

Read-only probes against hosted Supabase:

| Item | Current value |
|---|---|
| `app_settings.demo_orders_allowed` | `true`, updated `2026-11-25T00:03:43+02:00` |
| Orders | 51 total; 39 guest; 1 historical null email |
| Products | 69 total, all demo |
| Vendors | 6 total; 5 demo; 4 active, all demo; 2 pending |
| Settlement lines | 24 total: 11 paid, 6 Cairo open, 7 Alexandria voided |
| Mail outbox | 12 rows, all `pending`, all attempts 0 |
| `vendor_invitations` table | Missing (`PGRST205`) |
| `delivery_coverage_allows` behavior | Still restrictive (old function body), so migration 73 is not live |

Demo ordering is enabled. All four active vendors are demo vendors, and `_create_order` rejects demo vendors unless `app_settings.demo_orders_allowed` is true. A guest order was accepted at 2026-11-25 13:53:42 EET. Do not turn this setting off or disable demo ordering without an explicit owner decision.

The latest outbox rows were created at 2026-11-25 13:47:31 EET, before the 13:50:32 deployment, and say `SMTP is not configured`. The 13:53:42 order has no outbox rows. A successful send leaves no outbox row, so the latest order's delivery cannot be proven from the outbox alone.

## 4. Branch table

Ahead/behind values are `git rev-list --left-right --count <base>...<ref>`. "Behind HEAD" means commits in HEAD that the ref lacks.

| Ref | SHA | Relationship | Unique work | Disposition |
|---|---|---|---|---|
| `demo-readiness-stabilization` | `1b813d4` | Current local branch; 63 ahead/0 behind `main` | Current released line | Integration base. Do not rebase. |
| `fix/delivery-coverage-gate` | `1b813d4` | Same commit as current branch; production source | Same as HEAD | Deployed equivalent. Keep. |
| `origin/fix/delivery-coverage-gate` | `1b813d4` | Remote equivalent of deployed line | Same as HEAD | Current remote. Keep. |
| `main` / `origin/main` | `b369412` | 0 ahead/63 behind HEAD | None; release target | Stale. Merge into it later via approved PR and merge commit, not squash. |
| `muse/decision-closure-brevo` | `9788fb7` | Ancestor of HEAD; 3 behind HEAD; 60 ahead/0 behind `main` | None beyond HEAD | Included already. No action. |
| `muse/gifto-autonomous-improvement` | `8c90221` | Ancestor of HEAD; 10 behind HEAD; 53 ahead/0 behind `main` | None beyond HEAD | Included already. No action. |
| `origin/muse/p0-fixes` | `7848ccd` | Ancestor of HEAD; 66 behind HEAD; 0 ahead/3 behind `main` | None beyond HEAD | Included already. No action. |
| `audit/phase-2-refunds-orders-seo` | `25eb506` | Not an ancestor; 138 behind HEAD; 3 ahead/75 behind `main` | 3 unique commits: `7cf5ca9`, `49e9c29`, `25eb506` (docs/CI/RLS runner) | Exclude. Docs/CI are stale; current HEAD has 19 RLS suites and no `scripts/run-rls-suites.mjs`. |
| `origin/audit/phase-2-refunds-orders-seo` | `34f30a6` | Ancestor of HEAD; 138 behind HEAD | None | Superseded. Keep as history only. |
| `demo/catalogue-seed` | `473fa27` | Not an ancestor; 148 behind HEAD; 1 ahead/85 behind `main` | 1 unique commit; 170 files, +28,620/-244; documented 52 products, 4 active demo vendors, 5 categories, 52 JPEGs | Optional separate demo-asset work. Do not merge or import into hosted without approval. |
| `codex/logistics-wip` | `b71aa11` | Not an ancestor; 12 behind HEAD; 52 ahead/0 behind `main` | 1 unique commit; one file, +9/-13 | Exclude. Stale fallback hides courier/tracking/handover and makes courier search match nothing until migration 42, which is already applied. |
| `preview/search-overflow-security-headers` | `8a6eb4d` | Ancestor of HEAD; 147 behind HEAD; 0 ahead/84 behind `main` | None beyond HEAD | Included already. No action. |
| `origin/preview/search-overflow-security-headers` | `6d6e74a` | Ancestor of HEAD; 157 behind HEAD; 0 ahead/94 behind `main` | None | Included already. No action. |
| `origin/sprint-2.1/catalogue-readiness` | `8a6eb4d` | Ancestor of HEAD; 147 behind HEAD; 0 ahead/84 behind `main` | None | Included already. No action. |
| `origin/HEAD` | `b369412` | Points to `origin/main` | None | Stale default reference. |

There is no `origin/demo-readiness-stabilization`. The remote equivalent of the current local branch is `origin/fix/delivery-coverage-gate`. The current local branch has no upstream.

## 5. Commits since the last audit

`54c780b` was the last audited commit. HEAD contains five commits after it, not three:

| Commit | Change |
|---|---|
| `4081ec8` | Add vendor invitations (migration 72), PII masking, Brevo verifier, and restore list surfaces |
| `9788fb7` | Record implementation commit and verification status in docs |
| `72e7629` | Make delivery coverage informational at checkout (migration 73) |
| `45b2849` | Email order details to customers, vendors, and admins |
| `1b813d4` | Use Hobby-compatible daily cron schedule |

Diff `54c780b..HEAD`: 63 files, +5,515 / -693.

The previous audit's `dc5a59e` degradation is no longer live at HEAD. `4081ec8` restored the list surfaces:

- `src/app/vendor/orders/page.tsx` queries and displays `courier_name`, `tracking_ref`, and `handed_over_at`.
- `src/app/admin/settlements/page.tsx` queries and displays `paid_amount_minor`, `transfer_method`, `transfer_reference`, and `proof_note`.
- `src/app/admin/orders/page.tsx` now reads `commission_clawbacks`.
- `src/app/admin/refunds/page.tsx` now reads receipt, inspection, and return-courier fields.

The codex fallback remains an unmerged workaround for a schema condition that no longer exists. Do not use it as evidence that the current line still hides courier or proof data.

## 6. Integration base

- Base all approved integration work on `1b813d4`, not `main`.
- Do not merge `main` into the working branch and do not rebase; the current line is already deployed.
- Open a PR to `main` only after the release conditions are met. Use a merge commit, not squash.
- Preserve every existing branch and worktree. Do not force-push or delete refs.
- Exclude `codex/logistics-wip` and the local `audit` branch from the PR.
- Keep `demo/catalogue-seed` separate and optional. It is not part of production runtime.
- If production is configured to auto-deploy `main`, a merge can trigger a new production build. Obtain approval before merging.

## 7. Evidence gaps

- Production SHA comes from Vercel deployment metadata, not a runtime marker.
- Hosted migration history is not exposed through the PostgREST schemas visible to this project. Migrations 72 and 73 were tested by live behavior instead: the invitations table is missing and the coverage function still returns the old result.
- No authenticated production E2E or admin-session check was possible.
- `GIFTO_ENVIRONMENT` is unset, so runtime environment identity is `development`; no demo-environment banner appears.
- The outbox proves at least one earlier runtime saw no SMTP configuration, but current deployment SMTP is not directly verified.
- No current CI run was verified for HEAD; the local gates passed.

## 8. Source documents

- `docs/DATABASE_AND_MIGRATIONS.md`
- `docs/CI_CD_AND_DEPLOYMENT.md`
- `docs/LAUNCH_READINESS.md`
- `docs/SECURITY_AND_RLS.md`
- `docs/FINANCIAL_INTEGRITY.md`
- `docs/GIT_BRANCH_INVENTORY.md` (superseded for branch state)
- `docs/TESTING_AND_QUALITY.md` (baseline at `54c780b`)

## 9. Concurrent uncommitted changes

During this read-only reconciliation, the working tree changed at 18:48-18:58 EET outside this analysis. HEAD remained `1b813d4`; none of these changes were committed by this review.

| File | State |
|---|---|
| `next.config.ts` | Modified: wraps the config with `withSentryConfig` |
| `sentry.client.config.ts` | Modified: replay integration, sample rates, PII collection flag |
| `sentry.server.config.ts` | Modified: sample rate, PII collection flag |
| `sentry.edge.config.ts` | Modified: sample rate, PII collection flag |
| `src/proxy.ts` | Modified: adds the Sentry origin to `connect-src` |
| `docs/HOSTED_STATE.md` | Modified: claims local Sentry verification and pending production setup |
| `AGENTS.md` | Untracked: generated Next.js agent-rules block |

These changes were not authored, reviewed, tested, or included in the original reconciliation. They must not be staged accidentally. If they are intended for the release, review and test them separately; if not, preserve them for their owner to decide. The docs created by this review are the only files this analysis added.

**Update 2026-12-04:** the concurrent Sentry/Next changes were reviewed and tested
separately: lint, typecheck, Vitest 767/767, and a 55/55-page production build
pass; `@sentry/nextjs` 11.16.0 accepted `dataCollection.userInfo`, replay masks
text/inputs by default, and the CSP includes the Sentry origin. They are no longer
unreviewed. Production DSN, release/environment, source-map credentials, and live
error delivery remain unverified.
