-- Paid-return completion: allow the physical-return receipt to move a
-- suborder to 'returned' after its commission was already paid out.
--
-- Migration 43 records the recovery as a commission_clawbacks row and keeps
-- the paid settlement and commission entry untouched. But the physical return
-- is only completed later, when the vendor confirms receipt and
-- set_order_vendor_status moves the suborder to 'returned'. At that point
-- reverse_commission_on_return (migration 25) still saw the paid settlement's
-- unreleased line and raised, rolling back the receipt: a paid-then-returned
-- order could never be completed.
--
-- The trigger now distinguishes the settlement line's status:
--   * open settlement - still refuse; void or release it first (unchanged);
--   * paid settlement with a clawback - allow the status move and leave the
--     commission entry 'earned' (it was earned and paid; the clawback is the
--     reversal/recovery record);
--   * paid settlement without a clawback - refuse; the refund must be approved
--     first so the recovery is recorded;
--   * no settlement line - reverse the earned entry as before.

create or replace function public.reverse_commission_on_return()
returns trigger
language plpgsql security definer
set search_path = public
as $$
declare
  v_entry_id          uuid;
  v_settlement_status public.settlement_status;
begin
  if new.status <> 'returned' or old.status = 'returned' then
    return null;
  end if;

  select ce.id
    into v_entry_id
    from public.commission_entries ce
   where ce.order_vendor_id = new.id
   for update;

  if v_entry_id is null then
    return null;
  end if;

  select s.status
    into v_settlement_status
    from public.settlement_lines l
    join public.settlements s on s.id = l.settlement_id
   where l.commission_entry_id = v_entry_id
     and l.released_at is null
   order by s.created_at desc, s.id
   limit 1;

  if v_settlement_status = 'open' then
    raise exception 'This order''s commission is already part of an active settlement and cannot be reversed automatically.'
      using errcode = '23514';
  end if;

  if v_settlement_status = 'paid' then
    if exists (
      select 1
        from public.commission_clawbacks cb
       where cb.commission_entry_id = v_entry_id
    ) then
      -- The clawback already records the paid-return recovery. Do not flip
      -- the paid entry to reversed or touch the immutable paid settlement.
      return null;
    end if;

    raise exception 'This order''s commission was already paid out. Approve the refund first so the clawback is recorded before completing the return.'
      using errcode = '23514';
  end if;

  update public.commission_entries
     set status = 'reversed', reversed_at = now()
   where id = v_entry_id and status = 'earned';

  return null;
end;
$$;

revoke all on function public.reverse_commission_on_return()
  from public, anon, authenticated;

comment on function public.reverse_commission_on_return() is
  'Paid-return completion (D-08): an open settlement still blocks; a paid settlement with a clawback allows the returned status while leaving the paid entry earned; a paid settlement without a clawback blocks until the refund is approved; the no-settlement path reverses the earned entry.';
