# Monitoring setup (P0-02, H-17)

- Prepared: 2026-12-04
- Status: **CONFIG DEFINED, NOT YET CREATED** — no UptimeRobot account or monitor
  has been created, and no API key exists in the repo. Sentry is configured in
  code and verified locally, but production environment values are still unset.
- This document authorizes no account creation, secret entry, or hosted change.

## 1. UptimeRobot

Provider: **UptimeRobot** (free tier, 50 monitors, 5-minute checks). The provider
choice is Muse-recommended only; owner approval is still pending.

### Monitors to create (HTTP(s), 5-minute interval)

| Monitor | URL | Expected | Purpose |
|---|---|---|---|
| Gifto production — homepage | `https://gifto-marketplace.vercel.app/` | HTTP 200 | Storefront and deployment health |
| Gifto production — shops | `https://gifto-marketplace.vercel.app/shops` | HTTP 200 | Catalogue/database read path |
| Gifto production — login | `https://gifto-marketplace.vercel.app/login` | HTTP 200 | Auth surface reachable |
| Gifto production — checkout | `https://gifto-marketplace.vercel.app/checkout` | HTTP 200 | Checkout page reachable |
| Gifto production — admin guard | `https://gifto-marketplace.vercel.app/admin` | HTTP 200 after redirect to `/login` | Protected route redirects; do not follow into auth |
| Gifto production — cron (after setup) | `https://gifto-marketplace.vercel.app/api/cron/mail-outbox` | HTTP 200 with `CRON_SECRET` | Only enable after the Vercel env var is configured |

Notes:

- The production URL is public, not a secret.
- Do not monitor a staging URL until staging exists; staging remains open.
- The cron endpoint currently returns `503 Cron is not configured` without
  `CRON_SECRET`; do not create that monitor until the secret is set and a
  controlled run succeeds.
- Add the owner's email and/or SMS alert contact in the UptimeRobot dashboard.
  Record the contact here once it exists (do not commit the phone number if it
  is private; use a label such as "owner email").
- Alerts must be verified by pausing one monitor and confirming a delivery, then
  re-enabling it.

## 2. Sentry

Status: **local verification complete; production pending**.

The SDK is installed and configured in:

- `sentry.client.config.ts`
- `sentry.server.config.ts`
- `sentry.edge.config.ts`
- `src/instrumentation.ts`
- `next.config.ts` (wrapped with `withSentryConfig`)
- `src/proxy.ts` (Sentry ingest origin added to `connect-src`)

Local evidence:

- `@sentry/nextjs` 11.16.0; project `gifto-marketplace` in the `gifto-u6`
  organization.
- Local DSNs are set in `.env.local`; a controlled test error reached Sentry.
- Replay is enabled with default text/input masking; `dataCollection.userInfo`
  is `false`, so names, phone numbers, and addresses are not attached.
- Production build passes with the instrumentation and CSP.

Production still needs, in the correct Vercel environment scope:

| Variable | Scope | Purpose |
|---|---|---|
| `NEXT_PUBLIC_SENTRY_DSN` | Production | Browser error/replay events |
| `SENTRY_DSN` | Production | Server and edge events |
| `SENTRY_AUTH_TOKEN` | Build | Source-map upload (never expose to the client) |
| `SENTRY_ORG` / `SENTRY_PROJECT` | Build | Upload target; already defaults to `gifto-u6` / `gifto-marketplace` |

After deploying, trigger one controlled server error and one controlled browser
error, then confirm both arrive with a readable stack trace and no PII. Create
an alert rule for new issues and route it to the owner's email. Do not test with
real customer data.

## 3. Alert routing

| Signal | Tool | Route | Verified |
|---|---|---|---|
| Site down / non-200 | UptimeRobot | Owner email/SMS — contact not yet supplied | No |
| New application error | Sentry | Owner email — not yet configured in production | No |
| Cron/mail failure | Sentry or Vercel logs | Owner/admin — after `CRON_SECRET` setup | No |

Record the verification date and the person who confirmed each route. Until
then, monitoring remains a documented gap, not a live control.
