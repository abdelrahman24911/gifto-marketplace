# Gifto — Security Reassessment (2026-11-28)

- **Audit date:** 2026-11-28
- **Worktree:** `~/workspace/gifto-reassessment-2026-11-28`, branch `audit/reassessment-2026-11-28`, HEAD `d50b5c0` (`origin/staging`)
- **Baseline:** 2026-11-24 master audit, `SECURITY_AND_RLS.md` — 18 issues: P0 1 closed, P1 4, P2 8, P3 5. Financial risks R-01–R-12.
- **Method:** READ-ONLY code inspection at HEAD plus hosted read-only checks. RLS suites were executed by the testing pass (19/19 on disposable Postgres 16.15); this pass read the suites but did not execute them. Hosted RLS enforcement, Supabase Auth dashboard settings, and live email behaviour could not be verified.
- **Severity scale:** P1 = release-blocking / exploitable or data-exposing; P2 = real weakness with material impact; P3 = hardening / low impact. Every finding cites evidence.

## 0. Headline

**One P1 fixed in-app, two P1s partially fixed, one P1 still open — and the P1 fix introduced a new P2 bypass.** Vendor PII masking (P1-3) is implemented in the app's list/detail surfaces, but the new order emails added in `45b2849` send the full unmasked customer block to every vendor's inbox and all platform admins, bypassing the masking entirely (new finding **N-1**). Invitations (P1-4) are enforced in the app/RPC layer but not at the database layer against the vendor owner (new finding **N-2**). The signed-in checkout rate-limit fail-open (P1-2) is unchanged and still open. The auth rate-limit bypass (P1-1) is half fixed: login is now server-gated, signup still calls Supabase Auth directly from the browser.

**Net: pilot condition 6 (P1 fixes or written accepted risk) is PARTIAL, not closed.**

## 1. Previous P1 findings — current status

### P1-1 — Auth rate limiting bypassable — PARTIALLY FIXED

- **What changed:** login now goes through server-gated `signInAccount` (`src/app/[locale]/(auth)/quota-actions.ts`) with a fail-closed quota check before Supabase Auth.
- **What is still open:** signup still calls `supabase.auth.signUp` directly from the browser (`src/components/auth-form.tsx:86`); direct Auth-API calls bypass both gates. Supabase dashboard limits / CAPTCHA unverified (no dashboard access).
- **Evidence:** `quota-actions.ts` (login gate); `auth-form.tsx:86` (direct signup call).

### P1-2 — Signed-in checkout rate-limit fail-open — STILL OPEN (unchanged)

- `checkout/actions.ts:399-414` blocks only **guests** when the quota service is unavailable; signed-in users proceed. `src/lib/rate-limit.ts:25-26` still documents the fail-open.
- No change since the master audit. This is a checkout-abuse vector: a signed-in account can place orders without quota enforcement whenever the quota service is down.
- **Evidence:** `checkout/actions.ts:399-414`; `rate-limit.ts:25-26`.

### P1-3 — Staff see full customer PII — FIXED IN-APP, BYPASSED BY EMAIL (see N-1)

- **Fixed in-app:** `src/lib/vendor-pii.ts` gates full contact details to owner/manager/admin; lists mask name/phone unconditionally; no email in lists. Verified in vendor orders list/detail (`4081ec8`).
- **Bypass:** order emails (new in `45b2849`) send the full unmasked customer block to each vendor's inbox and all platform admins — see N-1 below. The masking fix is real but incomplete as a PII control until the email path is masked or scoped.
- **Evidence:** `src/lib/vendor-pii.ts`; `src/lib/mask-contact.ts`; `src/lib/mail.ts:721-760,1062+`.

### P1-4 — Invites grant membership before acceptance — PARTIALLY FIXED

- **Fixed in-app:** migration 72 + `accept_vendor_invitation` RPC enforce accept-before-membership in the application flow (invitation row → accept → membership; 7-day expiry, email/auth-user binding, email-confirmed gate, active-shop gate).
- **Still open at the DB layer:** the database still lets a vendor owner insert directly into `vendor_members` via PostgREST — see N-2 below. The app path is sound; the DB enforcement the master audit asked for is not complete.
- **Evidence:** `supabase/migrations/00000000000072_vendor_invitations.sql:1-210`; migration 15:87-93 (owner-insert RLS policy on `vendor_members`).

## 2. New findings

### N-1 (P2) — Order emails bypass all PII masking

- Every placed order emails the **full unmasked customer block** — name, phone, email, address, notes, gift message — to each vendor's inbox and to all platform admins (`src/lib/mail.ts:721-760`, `formatCustomerBlock` at `mail.ts:1062+`, via `notifyOrderPlaced` added in `45b2849`).
- This defeats the P1-3 masking fix for anyone with access to those inboxes (including vendor staff email accounts and any admin mailbox). The email path has no role-based scoping and no masking.
- **Fix direction (not implemented here):** mask/omit fields per recipient role in `notifyOrderPlaced`, or send vendors only the fields needed for fulfilment (name, phone, address — not email/notes/gift message unless required), and restrict the admin copy to platform admins only. Owner decision on what vendors legitimately need by email.

### N-2 (P2) — DB does not enforce invite-before-membership against the vendor owner

- The `vendor_members` owner-insert RLS policy (migration 15:87-93) lets a vendor owner insert a membership row directly via PostgREST, bypassing the invitation/acceptance flow entirely. Migration 72 enforces accept-before-membership only in the app/RPC layer.
- **Fix direction:** tighten the owner-insert policy so membership rows can only be created by the `accept_vendor_invitation` RPC (or add a DB trigger/guard requiring a corresponding accepted invitation), and add an RLS test for the direct-insert attempt.

### N-3 (P2) — R-01 completion path still dead after payout

- The physical-return leg of R-01 is unchanged: `reverse_commission_on_return` (migration 25, never redefined by 43/44/50/53/55) raises on **any** unreleased settlement line, so `confirm_refund_receipt` → `returned` rolls back in full for paid orders. A delivered, paid suborder can never reach `returned`; restock-after-inspection is unreachable for paid returns. See `BUSINESS_LOGIC_AUDIT.md` §12 for the full analysis, including why a naive fix risks double recovery (entry flipped `reversed` while a clawback exists).
- The money leg is fixed (migration 43 clawback). Severity High, unchanged from the master audit.

### N-4 (P3) — Checkout pre-fill conflates account email with recipient contact email

- `checkout/page.tsx:219` pre-fills `contact_email` from the signed-in account's email; `checkout/actions.ts:59,353,416` passes it verbatim. This is the root cause of the confirmed buyer-email leak (live test 2026-11-25: vendor's own email shown as buyer email). Any signed-in user — including a vendor/staff account buying from their own or another shop — gets their account email recorded as the buyer contact email, and vendors see it in full on the order detail.
- **Fix direction:** do not pre-fill `contact_email` from the account when the account is a vendor/staff account, or confirm/flag it at checkout. (Business/UX decision on the exact behaviour.)

### N-5 (P3) — Mail-outbox retry now daily (was every 5 minutes)

- `1b813d4` changed the Vercel cron from `*/5 * * * *` to daily `0 3 * * *` (Hobby-plan limit). Failed order emails now wait up to ~24h for automatic retry; the admin manual retry button is the only faster path. No backlog alerting exists (see P2-8).
- `.env.example:42` still says "every 5 minutes" (stale).

### N-6 (P3) — Admin vendor-onboarding fallback uses Supabase Auth SMTP, not Gifto mail

- `createVendor` (`src/app/admin/actions.ts:192-217`) sends the owner invite via Supabase `inviteUserByEmail` / `resetPasswordForEmail` — i.e. Supabase Auth SMTP — inconsistent with the forgot-password flow, which goes through Gifto's own mail module. Two different email paths with different configuration dependencies; the Auth-SMTP path is separately unconfigured/unverified.

### N-7 (P3) — `accept_vendor_invitation` silently keeps an existing role

- On conflict the RPC does `ON CONFLICT DO NOTHING`, silently keeping an existing member's role rather than surfacing that the invitee was already a member with a different role. Low impact, but silent behaviour in a membership-granting path.

## 3. Previous P2 findings — all still open

| # | Finding | Status / note |
|---|---|---|
| P2-1 | Revoked sessions usable for reads until JWT expiry | Open. Deliberate transient-failure fallback trusts local claims |
| P2-2 | No zod (input validation) | Open |
| P2-3 | No explicit CSRF protection / test | Open |
| P2-4 | `/api/gift-finder` unthrottled | Open |
| P2-5 | Raw Supabase Auth error text returned | Open |
| P2-6 | No central audit trail | Open. Also: no commission-rate-change history (`setCommissionRate` is a bare UPDATE) |
| P2-7 | Service-role client in unauthenticated paths | Open, slightly worse in count: **53 occurrences in `src/` now** (was 16 sites at baseline). Each is narrowly scoped, but there is no inventory/justification list |
| P2-8 | Silent email-notification failure, no outbox alerting | Open, slightly worse — daily cron (N-5) means failures sit longer before retry |

## 4. Previous P3 findings — all still open

| # | Finding | Status / note |
|---|---|---|
| P3-1 | `.env.example` discloses production Supabase project ref in a comment | Open (`hqusykdyjpruysxezsrn`). Project ref, not a secret — low impact |
| P3-2 | Guest cookie `secure` off outside production | Open |
| P3-3 | Server-action body size 30 MB | Open |
| P3-4 | CSP allows `'unsafe-inline'` for styles | Open |
| P3-5 | `x-forwarded-for` trust / IP bucket skew | Open |

## 5. Financial risks R-01–R-12 — status

| Risk | Status |
|---|---|
| R-01 return after payout cannot complete | **PARTIAL.** Money leg fixed (migration 43 clawback); physical leg still blocked (N-3). Severity High, unchanged |
| R-02 C1 trap realised (LEGACY backfill executed on hosted) | Still open (consequence, not a code defect — see D-11) |
| R-03 fabricated proof has no flag | Still open — no `is_legacy_proof` / `proof_source` column; LEGACY proof distinguishable only by `LEGACY-` prefix convention |
| R-04 paid settlements irreversible in-app | Still open — `void_settlement` refuses paid; no unpay/correct-paid RPC |
| R-05 return-courier payer | Implemented as a recorded payer (migration 52/61); no charge amount exists — see BUSINESS_LOGIC_AUDIT.md §8 |
| R-06 no COD cash ledger | Still open — no cash/cod ledger table; no bank/cash reconciliation; no reconciliation report/export |
| R-07 C1-related | Moot (C1 dead) |
| R-08 no total-vs-lines CHECK on settlements | Still open — check is procedural in `mark_settlement_paid` only |
| R-09, R-10, R-11, R-12 | Still open (per master audit; no change in this pass) |

## 6. Verified sound (no change required)

- **Cron route fail-closed:** `src/app/api/cron/mail-outbox/route.ts` — Bearer `CRON_SECRET`, timing-safe compare, 503 when unset, 401 on mismatch.
- **SECURITY DEFINER hygiene:** 0 of 159 functions lack `set search_path` (145 SECURITY DEFINER).
- **Anon EXECUTE:** only on 4 read-only helpers.
- **RLS coverage:** RLS on all 41 tables in repo (40 hosted + `vendor_invitations` from migration 72, not yet applied on hosted); no `using(true)` policy found.
- **Secrets:** 0 hardcoded-secret matches in the scan; demo mail guard central in `sendMail` (`isMailBlockedInDemo`).
- **Uploads:** magic-byte validation on all upload surfaces.
- **Migration 72 RLS test suite:** thorough (15 assertions, 468 lines) — read, not executed by this pass; executed as part of the 19/19 RLS run by the testing pass.
- **Settlement mark-paid validation:** exact-amount + transfer reference required; zero-net clawback-offset batches handled without fabricated proof (migration 43; TS mirror in `admin/settlements/actions.ts:200-340`).
- **Checkout quota:** guest path fail-closed; signed-in fail-open is P1-2 above.

## 7. Admin lockout — security assessment

- No code path explains the `admin@gifto.example` sign-in failure: no password mutation/rotation/rewrite in the sign-in path; demo-password rotation only touches `@demo.gifto.example` accounts (verified 2026-11-25, `scripts/demo-passwords.mjs:55`).
- "Invalid login credentials" means the stored password does not match (or the account does not exist / is unconfirmed — Supabase reports these identically). The reliable fix is a direct password reset in the Supabase dashboard; the reset email will almost certainly not arrive because the deployed app has no SMTP configured and password-reset emails are never enqueued.
- The quota fail-closed path is a secondary suspect only: a quota-service outage would produce a "temporarily unavailable / wait" message, not "Invalid login credentials".
- **Could not verify:** Supabase Auth dashboard settings (email confirmations, lockout/CAPTCHA, rate limits); the admin account's actual state; whether any other admin account exists.

## 8. What could NOT be verified

1. Hosted application of migrations 72/73 and hosted RLS enforcement (new invitation policies untested on hosted).
2. RLS suites executed by this pass — read only; execution evidence is the testing pass's 19/19 run on disposable Postgres 16.15 (CI uses Supabase Postgres 17.11 image; parity vs hosted not established).
3. Supabase Auth dashboard settings; admin sign-in failure cause; live email behaviour (no email sent in this pass).
4. Storage policies against real Storage (logo/cover objects).
5. R-01 failure mode at runtime (needs a targeted disposable-DB test — code analysis only).
6. Whether Vercel has Brevo SMTP env vars (blocks all email-dependent flows on the deployed app).
7. Service-role usage inventory — 53 occurrences counted, but each site's justification was not individually audited.
