-- B-03: COD cash ledger.
--
-- A delivered suborder creates one expected cash record. The shop (owner or
-- manager) or an administrator then records the cash actually collected. The
-- balance view compares collected cash with commission already remitted on
-- paid settlements, and the reconciliation view matches each collection to the
-- settlement line holding its commission.

create table public.cod_collections (
  id                uuid primary key default gen_random_uuid(),
  order_vendor_id   uuid not null unique
                      references public.order_vendors (id) on delete cascade,
  vendor_id         uuid not null references public.vendors (id) on delete restrict,
  currency          text not null default 'EGP' check (currency = 'EGP'),
  expected_minor    int not null check (expected_minor >= 0),
  collected_minor   int check (
    collected_minor is null
    or (collected_minor >= 0 and collected_minor <= expected_minor)
  ),
  collected_at      timestamptz,
  recorded_by       uuid references public.profiles (id) on delete set null,
  note              text check (note is null or length(note) <= 500),
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  constraint cod_collections_state_matches check (
    (collected_minor is null) = (collected_at is null)
  ),
  constraint cod_collections_recorder_matches check (
    collected_at is null or recorded_by is not null
  )
);

alter table public.cod_collections enable row level security;

create trigger cod_collections_set_updated_at
  before update on public.cod_collections
  for each row execute function public.set_updated_at();

create index cod_collections_vendor_idx
  on public.cod_collections (vendor_id, collected_at);

create index cod_collections_pending_idx
  on public.cod_collections (vendor_id)
  where collected_at is null;

create policy "cod_collections: vendor read"
  on public.cod_collections for select
  using (public.is_vendor_active_member(vendor_id));

create policy "cod_collections: platform admin read"
  on public.cod_collections for select
  using (public.is_platform_admin());

revoke all on table public.cod_collections
  from public, anon, authenticated;
grant select on table public.cod_collections to authenticated;

create or replace function public.record_cod_collection_expectation()
returns trigger
language plpgsql security definer
set search_path = public
as $$
begin
  if new.status <> 'delivered' or old.status = 'delivered' then
    return null;
  end if;

  insert into public.cod_collections (
    order_vendor_id, vendor_id, expected_minor
  ) values (
    new.id,
    new.vendor_id,
    new.subtotal_minor + new.delivery_fee_minor
  )
  on conflict (order_vendor_id) do nothing;

  return null;
end;
$$;

revoke all on function public.record_cod_collection_expectation()
  from public, anon, authenticated;

create trigger order_vendors_record_cod_expectation
  after update of status on public.order_vendors
  for each row execute function public.record_cod_collection_expectation();

insert into public.cod_collections (
  order_vendor_id, vendor_id, expected_minor
)
select ov.id, ov.vendor_id, ov.subtotal_minor + ov.delivery_fee_minor
  from public.order_vendors ov
 where ov.status = 'delivered'
on conflict (order_vendor_id) do nothing;

create or replace function public.record_cod_collection(
  p_order_vendor_id uuid,
  p_amount_minor int,
  p_collected_at timestamptz default now(),
  p_note text default null
)
returns uuid
language plpgsql security definer
set search_path = public
as $$
declare
  v_collection public.cod_collections%rowtype;
  v_uid        uuid := auth.uid();
  v_amount     int := p_amount_minor;
  v_at         timestamptz := coalesce(p_collected_at, now());
  v_note       text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if v_uid is null then
    raise exception 'Sign in to record cash collected.'
      using errcode = '42501';
  end if;

  select *
    into v_collection
    from public.cod_collections
   where order_vendor_id = p_order_vendor_id
   for update;

  if not found then
    raise exception 'This order line has no COD cash record.'
      using errcode = 'P0002';
  end if;

  if not (
    public.is_platform_admin()
    or public.is_vendor_manager(v_collection.vendor_id)
  ) then
    raise exception 'Only shop owners, managers or administrators can record COD cash.'
      using errcode = '42501';
  end if;

  if v_collection.collected_at is not null then
    raise exception 'COD cash was already recorded for this order line.'
      using errcode = '23505';
  end if;

  if v_amount is null
     or v_amount < 0
     or v_amount > v_collection.expected_minor then
    raise exception 'Cash collected must be between 0 and the expected amount.'
      using errcode = '22023';
  end if;

  if v_note is not null and length(v_note) > 500 then
    raise exception 'The cash note must be 500 characters or fewer.'
      using errcode = '22001';
  end if;

  if v_amount < v_collection.expected_minor and v_note is null then
    raise exception 'Add a note when the cash collected is less than expected.'
      using errcode = '22023';
  end if;

  update public.cod_collections
     set collected_minor = v_amount,
         collected_at = v_at,
         recorded_by = v_uid,
         note = v_note
   where id = v_collection.id;

  return v_collection.id;
end;
$$;

revoke all on function public.record_cod_collection(uuid, int, timestamptz, text)
  from public, anon;
grant execute on function public.record_cod_collection(uuid, int, timestamptz, text)
  to authenticated;

create or replace view public.vendor_cod_remittances
with (security_invoker = false, security_barrier = true)
as
select
  s.id as settlement_id,
  s.vendor_id,
  s.total_minor as amount_minor,
  s.paid_amount_minor,
  s.transfer_method,
  s.transfer_reference,
  s.proof_note,
  s.paid_at as remitted_at
from public.settlements s
where s.status = 'paid'
  and (
    public.is_platform_admin()
    or public.is_vendor_active_member(s.vendor_id)
  );

create or replace view public.vendor_cod_balances
with (security_invoker = false, security_barrier = true)
as
select
  v.id as vendor_id,
  v.name as vendor_name,
  count(c.id) as cash_records,
  coalesce(sum(c.expected_minor), 0) as expected_cash_minor,
  coalesce(sum(c.collected_minor), 0) as collected_cash_minor,
  coalesce(sum(c.expected_minor - coalesce(c.collected_minor, 0)), 0)
    as uncollected_cash_minor,
  coalesce((
    select sum(s.total_minor)
      from public.settlements s
     where s.vendor_id = v.id
       and s.status = 'paid'
  ), 0) as commission_remitted_minor,
  coalesce(sum(c.collected_minor), 0) - coalesce((
    select sum(s.total_minor)
      from public.settlements s
     where s.vendor_id = v.id
       and s.status = 'paid'
  ), 0) as cash_held_minor
from public.vendors v
left join public.cod_collections c on c.vendor_id = v.id
where public.is_platform_admin()
   or public.is_vendor_active_member(v.id)
group by v.id, v.name;

create or replace view public.vendor_cod_reconciliation
with (security_invoker = false, security_barrier = true)
as
select
  c.id,
  c.order_vendor_id,
  c.vendor_id,
  ov.order_id,
  o.public_reference,
  c.currency,
  c.expected_minor,
  c.collected_minor,
  c.expected_minor - coalesce(c.collected_minor, 0) as uncollected_minor,
  c.collected_at,
  c.note,
  ce.id as commission_entry_id,
  ce.amount_minor as commission_minor,
  sl.settlement_id,
  s.status as settlement_status,
  s.paid_at as settlement_paid_at
from public.cod_collections c
join public.order_vendors ov on ov.id = c.order_vendor_id
join public.orders o on o.id = ov.order_id
left join public.commission_entries ce on ce.order_vendor_id = c.order_vendor_id
left join public.settlement_lines sl on sl.commission_entry_id = ce.id
left join public.settlements s on s.id = sl.settlement_id
where public.is_platform_admin()
   or public.is_vendor_active_member(c.vendor_id);

revoke all on
  public.vendor_cod_remittances,
  public.vendor_cod_balances,
  public.vendor_cod_reconciliation
from public, anon;

grant select on
  public.vendor_cod_remittances,
  public.vendor_cod_balances,
  public.vendor_cod_reconciliation
to authenticated;
