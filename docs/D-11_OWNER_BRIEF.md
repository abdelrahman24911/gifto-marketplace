# D-11 — Owner brief: the two legacy paid settlements

- Prepared: 2026-12-04
- Status: **DECISION REQUIRED — nothing has been changed**
- Decision owner: Gifto owner/finance
- Evidence: `docs/FINANCIAL_INTEGRITY.md` §4-§5, `docs/MIGRATION_36_FINANCIAL_RECONCILIATION.md`
- Hosted state: migrations above 73 are **not applied**; this brief does not authorize a hosted change

## 1. The question in one paragraph

Two demo settlements on the hosted database are marked **paid**, but no money was
ever received for them. The "proof" fields were filled in later by an automatic
backfill, not by a real bank transfer. The total is **EGP 7,852.60**. Do you want
us to correct the record forward, restore the database from a backup taken before
the backfill, or accept the record as-is with a written annotation? The audit
recommends the forward correction if you want the ledger to be honest before the
pilot; whichever option you choose, it must be recorded in `docs/DECISIONS.md`.

## 2. What is in the hosted record

| Settlement | Vendor | Amount (piastres) | Amount (EGP) | Paid timestamp |
|---|---|---:|---:|---|
| `2c589855-3f11-4708-a8c3-7738ffa25e80` | Nile Blossoms (demo) | 305,760 | 3,057.60 | 2026-11-11 16:00 UTC |
| `7cadf821-22a4-409f-9617-6bfae5124b6e` | Legacy Engraving (demo) | 479,500 | 4,795.00 | 2026-11-11 16:00 UTC |
| **Total** | | **785,260** | **7,852.60** | |

Both rows are synthetic fixtures from `demo/catalogue-seed` commit `473fa27`.
They were created with demo notes and backdated timestamps. Migration 36's
backfill then supplied `transfer_reference = 'LEGACY-' || substr(id,1,8)`,
`transfer_method = 'other'`, and `paid_amount_minor = total_minor`. No transfer
exists. The two rows are the only paid settlements in the live ledger.

The other hosted settlements are Cairo Cocoa & Confections (open, 269,250
piastres) and Alexandria Toy Corner (voided, 76,200 piastres).

## 3. Why this matters

- The settlements table is the record of what Gifto has received. Today it says
  Gifto received EGP 7,852.60 that it did not receive.
- The fabricated proof is indistinguishable from a real transfer except by the
  `LEGACY-` prefix. A future reader or auditor cannot tell the difference without
  reading this history.
- The C1 correction package and its rollback **cannot run on hosted** because the
  backfill already filled the fields C1 expects to be empty. Do not run either.
- Editing migration 36 again will not fix the data: applied migrations do not
  re-run. Any correction must be a new migration.

## 4. Options

### Option A — Forward correction (audit recommendation)

Create a new, reviewed migration that reclassifies both settlements from `paid`
to `open`, clears `paid_at` and `paid_by`, and records an explicit correction
reason while preserving the settlement IDs, totals, lines, commission entries,
vendor links, and notes. Then update the demo seeder and documentation.

- **Best for:** an honest ledger and a clean pilot audit trail.
- **Cost:** the two demo vendors will again show open settlements; that is the
  truthful state until someone actually pays. The change is visible in the admin
  UI.
- **Prerequisites:** database backup or verified PITR, a dry run on a disposable
  database, two-person review, and an approved hosted maintenance window.
- **Risk:** low if the migration is written as a narrow, idempotent correction and
  is never combined with C1.

### Option B — Restore from a backup/PITR point taken before the backfill

Restore the database to a point before migration 36's backfill, then replay the
safe later migrations.

- **Best for:** a clean historical record with no forward-only correction.
- **Cost:** high operational risk; any orders, users, or settings created after
  the restore point are lost unless separately preserved. Hosted currently has
  live order activity, so this is the riskiest option.
- **Prerequisites:** verified backup, restore drill, explicit data-loss
  acceptance, and a full post-restore verification.
- **Recommendation:** only if the owner has a verified restore point and accepts
  the loss window. Otherwise do not choose B.

### Option C — Accept the record as-is and annotate it

Leave the two settlements paid, add a written owner/finance acceptance, and add a
non-destructive marker/annotation (for example a documentation note or a future
`proof_source` flag) so no one mistakes the proof for a real transfer.

- **Best for:** demo data that will be deleted before any real pilot accounting.
- **Cost:** the live ledger still says money was received when it was not. Any
  real reporting must exclude these rows manually until they are removed.
- **Prerequisites:** a written statement that this is accepted, the exact rows it
  covers, and a plan to retire or replace the demo data.
- **Risk:** medium — it preserves a false attestation and relies on people
  remembering the exception.

## 5. Recommendation

Choose **Option A** if the hosted demo ledger will be used for any pilot
reporting, reconciliation, or investor/accountant review. It is the only option
that makes the record true without risking unrelated data.

Choose **Option C** only if you confirm that these are disposable demo records
and will be removed before pilot accounting begins. Even then, record the
acceptance in `docs/DECISIONS.md`.

Do not choose Option B without a verified restore point and an explicit
acceptance of the data-loss window.

## 6. What happens after you decide

1. Record the decision in `docs/DECISIONS.md` as D-11 with the date, choice,
   rationale, and the exact settlement IDs covered.
2. For Option A: write a new migration (next free number after 77), rehearse it
   on the disposable PostgreSQL cluster, run the full SQL/RLS suites, and obtain
   two-person review before any hosted apply.
3. For Option B: schedule the restore with the owner, preserve the current
   evidence snapshot, and verify the restored data before reopening writes.
4. For Option C: add the acceptance and an exclusion note to
   `docs/FINANCIAL_INTEGRITY.md`; keep the demo rows clearly labeled.
5. Update the migration-36 documentation in the same change so the record and
   the docs do not diverge again.

## 7. Decision and sign-off

Please reply with one of:

- **A — correct forward** (recommended), or
- **B — restore from backup/PITR** (state the restore point), or
- **C — accept and annotate** (state why the demo rows are disposable).

Signature / date: ______________________________

No hosted write, migration, C1 run, or data deletion will happen before this
sign-off.
