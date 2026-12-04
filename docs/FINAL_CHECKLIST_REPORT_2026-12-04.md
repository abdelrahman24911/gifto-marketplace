# Gifto — final checklist report

- Date: 2026-12-04
- Branch: `fix/checklist-2026-12-04`
- Gate commit: `b268534`; branch tip is the final docs commit containing this report
- Merge target: `main` at `b369412` (ancestor; 0 behind, 83 ahead including this report commit)
- Remote/PR: none — this branch has no upstream and nothing was pushed
- Hosted state: unchanged; highest applied migration is 73
- Working tree at report time: clean

## 1. Verdict

The local branch is ready for review as a **merge candidate**. All code and
database gates pass locally, the new COD ledger is tested, and the P1 fixes are
in place.

It is **not ready to merge or deploy to production yet**. Migrations 74-77 are
unapplied on hosted, D-11 still needs the owner's decision, and the owner-only
operational items in §7 remain open. No push, merge, deployment, hosted
migration, email, or data change was performed.

## 2. Gates (2026-12-04)

| Gate | Result |
|---|---|
| `npm run lint` | PASS |
| `npm run typecheck` | PASS |
| `npm test` | PASS — 83 files, 778/778 tests |
| `npm run build` | PASS — 55/55 pages, Tailwind verification PASS |
| `npm run check:i18n` | PASS — 788 translator calls, 648 shared keys |
| SQL/RLS suites | PASS — 20/20 suites, each on a fresh schema |
| COD ledger SQL suite | PASS — 14/14 tests |

The SQL verification used a disposable PostgreSQL 18 cluster on port 55432
(`gifto_cod_test`), with a full `public` schema reset, storage stub, all
migrations, and test helpers before every suite. The committed
`scripts/run-rls-suites.sh` cannot target that port (it requires 5432 and the
rehearsal marker), so the manual loop was used. Running all suites sequentially
without a reset produces false cross-suite failures; that is a runner limitation,
not a regression.

## 3. The seven reassessment claims

All seven claimed-done items remain verified:

| Claim | Status |
|---|---|
| Reassessment scores and closed-pilot conditions | Verified in `docs/MASTER_PROJECT_AUDIT.md` and the readiness records: 75/100 public not-ready; closed pilot conditionally ready with 1/6 conditions met |
| Hosted-schema degradation reverted | Verified: vendor/admin lists again read courier, proof, clawback, and refund fields |
| Brevo local send | Verified: 2026-11-24 send through `smtp-relay.brevo.com:587`, timeout 10000 |
| Delivery-coverage fix | Verified in migration 73 and its tests; still unapplied on hosted |
| Invitations, vendor PII masking, order emails | Verified in code, migrations 72/76, and RLS tests |
| Previous baseline gates | Superseded by the stronger 2026-12-04 gates in §2 |
| D-06–D-09 decisions | Verified as settled in `docs/DECISIONS.md` |

## 4. Work completed on this branch

| Commit | Change | Evidence |
|---|---|---|
| `96d9a5e` | Vendor logistics route | `/vendor/logistics`, nav, filtered/paginated shipped/delivered list |
| `9dcc9e3` | Checkout contact prefill scoped to customers | Admin/multi-shop users no longer get account-contact prefill |
| `6a455b2` | Vendor order emails limited | Vendor messages omit account email, gift message, and free-form notes |
| `bcc1a57` | Signup quota server gate | Signup goes through `signUpAccount` before Supabase Auth |
| `9af2abe` | Signed-in checkout quota fails closed | No fail-open when the quota service is unavailable |
| `b222abd` | Invite-only vendor memberships | Owner direct inserts removed; invitation/admin paths remain |
| `48e1e32` | Paid returns after clawback | Paid line with clawback can complete; paid without clawback asks for refund approval first |
| `af3a012` | Database vendor PII masking | Restricted parent-order reads, masked views, ID-only search RPC |
| `e763035` | Masking-helper grants | Added `authenticated` execute grants; fixes `permission denied for function vendor_mask_name` |
| `8db20d5` | Roster test alignment | Foundation/onboarding/vendor-dashboard suites now assert invite-only inserts |
| `cf1827e` | COD cash ledger | Migration 77, order-detail form/action, vendor finance card, admin settlement card, types, 14-test SQL suite |
| `b268534` | Documentation | Financial-integrity update, monitoring setup, D-11 owner brief |

### COD ledger (B-03)

- `cod_collections` stores one expectation per delivered `order_vendor`; expected
  cash is `subtotal_minor + delivery_fee_minor`.
- The delivery trigger creates the expectation; existing delivered rows are
  backfilled.
- `record_cod_collection` permits one collection per line, amount 0..expected,
  note required when short, and only owners/managers/admins.
- `vendor_cod_remittances` derives remittances from paid settlements (no
  duplicated remittance table).
- `vendor_cod_balances` exposes expected, collected, uncollected, remitted, and
  held cash.
- `vendor_cod_reconciliation` links each collection to its commission entry and
  settlement line/status.
- RLS: active vendor members and admins read; direct writes are revoked;
  authenticated select and RPC execute are granted.
- UI: COD cash status and record form on `/vendor/orders/[id]`, cash position on
  `/vendor/finance`, and an admin view on `/admin/settlements/[id]`.
- Verification includes 155000 expected / 145000 collected / 8000 remitted /
  137000 held in the SQL suite.

### Payout proof (A-16)

The existing structured proof record — method, reference, amount, paid date, and
recorded-by — already meets A-16's minimum. It is shown in admin settlement
detail. No attachment upload or bank verification was added; R-05 remains a
known limitation. The new COD reconciliation is the cash-side matching view.

## 5. Migration state

| Migration | Local branch | Hosted | Notes |
|---|---|---|---|
| 74 — invite-only membership | Present | **Not applied** | Blocks direct owner inserts |
| 75 — paid return after clawback | Present | **Not applied** | Fixes R-01 |
| 76 — vendor PII masking | Present | **Not applied** | Includes the authenticated grant fix |
| 77 — COD cash ledger | Present | **Not applied** | New tables, trigger, RPC, views, RLS |

Apply 74-77 in order, with a verified backup, two-person review, and the full
RLS suite. Do not edit applied migration 36 or run C1.

## 6. D-11

The owner brief is `docs/D-11_OWNER_BRIEF.md`. It explains, in plain language,
the two synthetic paid settlements worth **EGP 7,852.60**, why their proof was
fabricated by migration 36's backfill, and the three options:

- **A — forward correction** (recommended for an honest ledger),
- **B — backup/PITR restore** (only with a verified restore point),
- **C — accept and annotate** (only if the demo rows are disposable).

No decision has been made. No hosted correction, C1 run, or data deletion was
performed.

## 7. Remaining owner/hosted actions

| Action | Owner | Why it blocks release |
|---|---|---|
| Decide D-11 and record it in `docs/DECISIONS.md` | Owner/finance | The live ledger still contains a false paid attestation |
| Apply migrations 74-77 in order | Authorized operator | Hosted code/schema would otherwise drift |
| Run 20/20 RLS suites against the applied schema | Authorized operator | Proves the new policies and COD ledger |
| Reset the admin password for `admin@gifto.example` | Owner | Live admin sign-in is broken |
| Cancel or resolve live order `2f70eecb` / `GFT-045389748957` | Owner | It remains `placed`, 680 EGP COD |
| Keep `demo_orders_allowed = true` until an explicit decision | Owner | Turning it off breaks the demo catalogue |
| Configure Brevo + `CRON_SECRET` / `MAIL_ADMIN_TO` in Vercel | Owner | Mail outbox cannot drain |
| Create UptimeRobot monitors and set production Sentry values | Owner | Monitoring is documented but not live |
| Apply migration 73 and verify informational coverage | Authorized operator | Hosted still has the old restrictive behavior |
| Open the PR and merge with a merge commit | Approver | No push/merge/deploy was authorized |

## 8. Merge preparation

- `main` is an ancestor of this branch; no rebase is required.
- Branch relationship is **0 behind / 83 ahead** of `main`, including this report commit.
- Use a **merge commit**, not squash, so ancestry stays reviewable.
- The worktree is clean and every commit is focused.
- No remote branch, PR, deployment, or production change was created.
- Staging, backup-drill evidence, branch protection, and authenticated production
  E2E remain open operational gates.
- The previous reconciliation docs (`FINAL_BRANCH_RECONCILIATION.md`,
  `INTEGRATION_STRATEGY.md`) describe the older `1b813d4` base; use this report
  for the current branch/migration state.

## 9. Documentation updated

- `docs/FINANCIAL_INTEGRITY.md` — branch status for R-01, B-03, A-16, and the
  remaining hosted limits.
- `docs/D-11_OWNER_BRIEF.md` — new plain-language owner decision brief.
- `docs/monitoring/UPTIME_ROBOT.md` — UptimeRobot monitors, Sentry production
  variables, alert routing, and verification requirements.
- `supabase/tests/rls_cod_ledger_test.sql` — new COD/RLS/balance/reconciliation
  suite.
