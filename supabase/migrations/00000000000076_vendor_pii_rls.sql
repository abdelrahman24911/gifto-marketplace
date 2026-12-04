-- P1-3: vendor staff must not be able to read full customer contact details
-- directly through PostgREST.
--
-- "orders: vendor read" used is_order_shop_member(), so every active member
-- (including read-only staff) could select the full parent order row and see
-- recipient name, phone and email. The UI masked those fields for staff, but
-- the database did not.
--
-- This migration:
--   1. narrows direct parent-order reads to owners/managers (staff lose access);
--   2. adds masked summary/detail views for vendor pages;
--   3. adds an id-scoped search RPC so staff can still search their own orders
--      without receiving the matched contact values.

-- ---------------------------------------------------------------------------
-- Masking helpers (mirror src/lib/mask-contact.ts)
-- ---------------------------------------------------------------------------

create or replace function public.vendor_mask_name(p_name text)
returns text
language plpgsql
immutable
set search_path = public
as $$
declare
  v_parts text[];
  v_first text;
  v_last  text;
begin
  if p_name is null or btrim(p_name) = '' then
    return '-';
  end if;

  v_parts := regexp_split_to_array(btrim(p_name), '\s+');
  v_first := v_parts[1];

  if array_length(v_parts, 1) = 1 then
    return case
      when char_length(v_first) > 1 then left(v_first, 1) || '.'
      else v_first
    end;
  end if;

  v_last := v_parts[array_length(v_parts, 1)];
  return v_first || ' ' || left(v_last, 1) || '.';
end;
$$;

create or replace function public.vendor_mask_phone(p_phone text)
returns text
language plpgsql
immutable
set search_path = public
as $$
declare
  v_digits text;
begin
  v_digits := regexp_replace(coalesce(p_phone, ''), '\D', '', 'g');
  if v_digits = '' then
    return '-';
  end if;
  if char_length(v_digits) <= 2 then
    return '••';
  end if;
  return repeat('•', char_length(v_digits) - 2) || right(v_digits, 2);
end;
$$;

create or replace function public.vendor_mask_email(p_email text)
returns text
language plpgsql
immutable
set search_path = public
as $$
declare
  v_at int;
  v_domain text;
begin
  if p_email is null then
    return null;
  end if;

  v_at := position('@' in p_email);
  if v_at <= 1 then
    return '•••';
  end if;

  v_domain := substr(p_email, v_at + 1);
  if v_domain = '' then
    return '•••';
  end if;

  return left(p_email, 1) || '•••@' || v_domain;
end;
$$;

revoke all on function
  public.vendor_mask_name(text),
  public.vendor_mask_phone(text),
  public.vendor_mask_email(text)
from public;
grant execute on function
  public.vendor_mask_name(text),
  public.vendor_mask_phone(text),
  public.vendor_mask_email(text)
to authenticated;

-- ---------------------------------------------------------------------------
-- Manager-only direct order reads
-- ---------------------------------------------------------------------------

create or replace function public.is_order_shop_manager(p_order_id uuid)
returns boolean
language sql stable security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.order_vendors ov
    where ov.order_id = p_order_id
      and public.is_vendor_manager(ov.vendor_id)
  );
$$;

revoke all on function public.is_order_shop_manager(uuid) from public, anon;
grant execute on function public.is_order_shop_manager(uuid) to authenticated;

drop policy if exists "orders: vendor read" on public.orders;
drop policy if exists "orders: vendor manager read" on public.orders;
create policy "orders: vendor manager read"
  on public.orders for select
  using (public.is_order_shop_manager(id));

-- ---------------------------------------------------------------------------
-- Masked vendor projections
-- ---------------------------------------------------------------------------

create or replace view public.vendor_order_summaries
with (security_invoker = false, security_barrier = true)
as
select
  o.id,
  o.public_reference,
  public.vendor_mask_name(o.recipient_name) as recipient_name,
  public.vendor_mask_phone(o.contact_phone) as contact_phone,
  o.address_line,
  o.city,
  o.governorate,
  o.notes,
  o.gift_wrap,
  o.gift_message,
  o.preferred_delivery_date,
  o.delivery_time_note,
  o.created_at
from public.orders o
where exists (
  select 1
  from public.order_vendors ov
  where ov.order_id = o.id
    and public.is_vendor_active_member(ov.vendor_id)
);

create or replace view public.vendor_order_details
with (security_invoker = false, security_barrier = true)
as
select
  o.id,
  o.public_reference,
  case
    when exists (
      select 1
      from public.order_vendors ov
      where ov.order_id = o.id
        and public.is_vendor_manager(ov.vendor_id)
    ) then o.recipient_name
    else public.vendor_mask_name(o.recipient_name)
  end as recipient_name,
  case
    when exists (
      select 1
      from public.order_vendors ov
      where ov.order_id = o.id
        and public.is_vendor_manager(ov.vendor_id)
    ) then o.contact_phone
    else public.vendor_mask_phone(o.contact_phone)
  end as contact_phone,
  case
    when exists (
      select 1
      from public.order_vendors ov
      where ov.order_id = o.id
        and public.is_vendor_manager(ov.vendor_id)
    ) then o.contact_email
    else public.vendor_mask_email(o.contact_email)
  end as contact_email,
  o.address_line,
  o.city,
  o.governorate,
  o.notes,
  o.gift_wrap,
  o.gift_message,
  o.preferred_delivery_date,
  o.delivery_time_note,
  o.created_at
from public.orders o
where exists (
  select 1
  from public.order_vendors ov
  where ov.order_id = o.id
    and public.is_vendor_active_member(ov.vendor_id)
);

revoke all on public.vendor_order_summaries, public.vendor_order_details
  from public, anon;
grant select on public.vendor_order_summaries, public.vendor_order_details
  to authenticated;

comment on view public.vendor_order_summaries is
  'Vendor list projection: always masks recipient name/phone, including for owners and managers.';
comment on view public.vendor_order_details is
  'Vendor detail projection: full contact for owners/managers, masked for staff.';

-- ---------------------------------------------------------------------------
-- Id-scoped search for staff (returns no contact values)
-- ---------------------------------------------------------------------------

create or replace function public.search_vendor_orders(
  p_vendor_id uuid,
  p_term text
)
returns setof uuid
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_term text;
begin
  if not public.is_vendor_active_member(p_vendor_id) then
    return;
  end if;

  v_term := replace(replace(replace(coalesce(p_term, ''), '\', '\\'), '%', '\%'), '_', '\_');

  return query
    select distinct o.id
    from public.orders o
    join public.order_vendors ov on ov.order_id = o.id
    where ov.vendor_id = p_vendor_id
      and (
        o.public_reference ilike '%' || v_term || '%' escape '\'
        or o.recipient_name ilike '%' || v_term || '%' escape '\'
        or o.contact_phone ilike '%' || v_term || '%' escape '\'
      )
    limit 100;
end;
$$;

revoke all on function public.search_vendor_orders(uuid, text) from public, anon;
grant execute on function public.search_vendor_orders(uuid, text) to authenticated;

comment on function public.search_vendor_orders(uuid, text) is
  'Searches one vendor''s own orders by reference, recipient or phone and returns IDs only, so staff never receive matched PII.';
