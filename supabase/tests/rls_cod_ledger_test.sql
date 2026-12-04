-- B-03: COD cash ledger, balance and settlement reconciliation.
-- Runs after all migrations against a bare disposable database.

\set ON_ERROR_STOP on

do $$
begin
  if current_setting('gifto.rls_test_disposable', true) is distinct from 'yes' then
    raise exception 'Refusing to run destructive RLS tests. Start a disposable database and SET gifto.rls_test_disposable = ''yes'' in the same psql session.';
  end if;
end $$;

begin;

delete from public.settlements
 where vendor_id in (
   '47100000-0000-0000-0000-000000000001',
   '47100000-0000-0000-0000-000000000002'
 );
delete from public.orders
 where id in (
   '67100000-0000-0000-0000-000000000001',
   '67100000-0000-0000-0000-000000000002',
   '67100000-0000-0000-0000-000000000003'
 );
delete from public.vendors
 where id in (
   '47100000-0000-0000-0000-000000000001',
   '47100000-0000-0000-0000-000000000002'
 );
delete from auth.users where email like '%@cod.gifto.test';

insert into auth.users (id, email) values
  ('17100000-0000-0000-0000-000000000001', 'owner-a@cod.gifto.test'),
  ('17100000-0000-0000-0000-000000000002', 'staff-a@cod.gifto.test'),
  ('17100000-0000-0000-0000-000000000003', 'owner-b@cod.gifto.test'),
  ('37100000-0000-0000-0000-000000000001', 'admin@cod.gifto.test');

alter table public.profiles disable trigger profiles_protect_platform_admin;
update public.profiles set is_platform_admin = true
 where id = '37100000-0000-0000-0000-000000000001';
alter table public.profiles enable trigger profiles_protect_platform_admin;

insert into public.vendors (id, name, slug, status, commission_rate) values
  ('47100000-0000-0000-0000-000000000001', 'COD Shop A', 'cod-shop-a', 'active', 0.0800),
  ('47100000-0000-0000-0000-000000000002', 'COD Shop B', 'cod-shop-b', 'active', 0.1000);

insert into public.vendor_members (vendor_id, profile_id, role) values
  ('47100000-0000-0000-0000-000000000001', '17100000-0000-0000-0000-000000000001', 'owner'),
  ('47100000-0000-0000-0000-000000000001', '17100000-0000-0000-0000-000000000002', 'staff'),
  ('47100000-0000-0000-0000-000000000002', '17100000-0000-0000-0000-000000000003', 'owner');

insert into public.orders (
  id, user_id, status, subtotal_minor, delivery_fee_minor, total_minor,
  recipient_name, contact_phone, address_line, city, governorate
) values
  (
    '67100000-0000-0000-0000-000000000001',
    '17100000-0000-0000-0000-000000000001',
    'shipped', 100000, 0, 100000,
    'COD Buyer One', '01000000001', '1 COD Street', 'Cairo', 'Cairo'
  ),
  (
    '67100000-0000-0000-0000-000000000002',
    '17100000-0000-0000-0000-000000000001',
    'shipped', 50000, 5000, 55000,
    'COD Buyer Two', '01000000002', '2 COD Street', 'Cairo', 'Cairo'
  ),
  (
    '67100000-0000-0000-0000-000000000003',
    '17100000-0000-0000-0000-000000000003',
    'shipped', 20000, 0, 20000,
    'COD Buyer Three', '01000000003', '3 COD Street', 'Giza', 'Giza'
  );

insert into public.order_vendors (
  id, order_id, vendor_id, status, subtotal_minor, delivery_fee_minor,
  commission_rate, shipped_at
) values
  (
    '77100000-0000-0000-0000-000000000001',
    '67100000-0000-0000-0000-000000000001',
    '47100000-0000-0000-0000-000000000001',
    'shipped', 100000, 0, 0.0800, now()
  ),
  (
    '77100000-0000-0000-0000-000000000002',
    '67100000-0000-0000-0000-000000000002',
    '47100000-0000-0000-0000-000000000001',
    'shipped', 50000, 5000, 0.0800, now()
  ),
  (
    '77100000-0000-0000-0000-000000000003',
    '67100000-0000-0000-0000-000000000003',
    '47100000-0000-0000-0000-000000000002',
    'shipped', 20000, 0, 0.1000, now()
  );

update public.order_vendors
   set status = 'delivered'
 where id in (
   '77100000-0000-0000-0000-000000000001',
   '77100000-0000-0000-0000-000000000002',
   '77100000-0000-0000-0000-000000000003'
 );

do $$
declare
  v_expected int;
begin
  select expected_minor into v_expected
    from public.cod_collections
   where order_vendor_id = '77100000-0000-0000-0000-000000000002';

  if v_expected is distinct from 55000 then
    raise exception 'TEST 1 FAILED: expected cash is %, not the subtotal plus delivery fee', v_expected;
  end if;
  raise notice 'TEST 1 PASSED: delivery opens a COD expectation for subtotal plus delivery fee';
end $$;

do $$
begin
  if has_table_privilege('anon', 'public.cod_collections', 'select')
     or has_table_privilege('anon', 'public.vendor_cod_balances', 'select')
     or has_table_privilege('anon', 'public.vendor_cod_reconciliation', 'select') then
    raise exception 'TEST 2 FAILED: anon can read the COD ledger';
  end if;

  if has_table_privilege('authenticated', 'public.cod_collections', 'insert')
     or has_table_privilege('authenticated', 'public.cod_collections', 'update')
     or has_table_privilege('authenticated', 'public.cod_collections', 'delete') then
    raise exception 'TEST 2 FAILED: authenticated can write cod_collections directly';
  end if;

  if not has_function_privilege(
    'authenticated',
    'public.record_cod_collection(uuid,integer,timestamptz,text)',
    'execute'
  ) then
    raise exception 'TEST 2 FAILED: authenticated cannot call record_cod_collection';
  end if;
  raise notice 'TEST 2 PASSED: the ledger is read-only except through the collection RPC';
end $$;

set role authenticated;
set request.jwt.claim.sub = '17100000-0000-0000-0000-000000000001';
set request.jwt.claims = '{"sub":"17100000-0000-0000-0000-000000000001"}';
do $$
declare
  v_count int;
begin
  select count(*) into v_count from public.cod_collections;
  if v_count <> 2 then
    raise exception 'TEST 3 FAILED: shop A owner sees % collections, expected 2', v_count;
  end if;
  raise notice 'TEST 3 PASSED: shop A owner sees its two collections';
end $$;

set role authenticated;
set request.jwt.claim.sub = '17100000-0000-0000-0000-000000000002';
set request.jwt.claims = '{"sub":"17100000-0000-0000-0000-000000000002"}';
do $$
declare
  v_count int;
begin
  select count(*) into v_count from public.cod_collections;
  if v_count <> 2 then
    raise exception 'TEST 4 FAILED: staff sees % collections, expected 2', v_count;
  end if;
  raise notice 'TEST 4 PASSED: active staff can read the shop cash ledger';
end $$;

set role authenticated;
set request.jwt.claim.sub = '17100000-0000-0000-0000-000000000003';
set request.jwt.claims = '{"sub":"17100000-0000-0000-0000-000000000003"}';
do $$
declare
  v_count int;
begin
  select count(*) into v_count from public.cod_collections;
  if v_count <> 1 then
    raise exception 'TEST 5 FAILED: shop B owner sees % collections, expected 1', v_count;
  end if;
  raise notice 'TEST 5 PASSED: shop B owner cannot see shop A cash records';
end $$;

set role authenticated;
set request.jwt.claim.sub = '37100000-0000-0000-0000-000000000001';
set request.jwt.claims = '{"sub":"37100000-0000-0000-0000-000000000001"}';
do $$
declare
  v_count int;
begin
  select count(*) into v_count from public.cod_collections;
  if v_count <> 3 then
    raise exception 'TEST 6 FAILED: admin sees % collections, expected 3', v_count;
  end if;
  raise notice 'TEST 6 PASSED: platform admin sees every collection';
end $$;

set role authenticated;
set request.jwt.claim.sub = '17100000-0000-0000-0000-000000000002';
set request.jwt.claims = '{"sub":"17100000-0000-0000-0000-000000000002"}';
do $$
declare
  v_blocked boolean := false;
begin
  begin
    perform public.record_cod_collection(
      '77100000-0000-0000-0000-000000000001', 100000, now(), null
    );
  exception when sqlstate '42501' then
    v_blocked := true;
  end;

  if not v_blocked then
    raise exception 'TEST 7 FAILED: staff recorded cash';
  end if;
  raise notice 'TEST 7 PASSED: staff cannot record cash';
end $$;

set role authenticated;
set request.jwt.claim.sub = '17100000-0000-0000-0000-000000000001';
set request.jwt.claims = '{"sub":"17100000-0000-0000-0000-000000000001"}';
do $$
declare
  v_blocked boolean := false;
begin
  begin
    perform public.record_cod_collection(
      '77100000-0000-0000-0000-000000000003', 20000, now(), null
    );
  exception when sqlstate '42501' then
    v_blocked := true;
  end;

  if not v_blocked then
    raise exception 'TEST 8 FAILED: shop A owner recorded shop B cash';
  end if;
  raise notice 'TEST 8 PASSED: a shop cannot record another shop''s cash';
end $$;

set role authenticated;
set request.jwt.claim.sub = '17100000-0000-0000-0000-000000000001';
set request.jwt.claims = '{"sub":"17100000-0000-0000-0000-000000000001"}';
do $$
declare
  v_blocked boolean := false;
begin
  begin
    perform public.record_cod_collection(
      '77100000-0000-0000-0000-000000000002', 55001, now(), null
    );
  exception when sqlstate '22023' then
    v_blocked := true;
  end;

  if not v_blocked then
    raise exception 'TEST 9 FAILED: an amount above expected was accepted';
  end if;

  v_blocked := false;
  begin
    perform public.record_cod_collection(
      '77100000-0000-0000-0000-000000000002', 45000, now(), null
    );
  exception when sqlstate '22023' then
    v_blocked := true;
  end;

  if not v_blocked then
    raise exception 'TEST 9 FAILED: a short amount without a note was accepted';
  end if;
  raise notice 'TEST 9 PASSED: over-collection and unexplained shortages are rejected';
end $$;

set role authenticated;
set request.jwt.claim.sub = '17100000-0000-0000-0000-000000000001';
set request.jwt.claims = '{"sub":"17100000-0000-0000-0000-000000000001"}';
do $$
declare
  v_id uuid;
  v_collected int;
  v_recorded_by uuid;
  v_blocked boolean := false;
begin
  v_id := public.record_cod_collection(
    '77100000-0000-0000-0000-000000000002',
    45000,
    now(),
    'Customer short-paid at the door'
  );

  if v_id is null then
    raise exception 'TEST 10 FAILED: collection RPC returned no id';
  end if;

  select collected_minor, recorded_by
    into v_collected, v_recorded_by
    from public.cod_collections
   where order_vendor_id = '77100000-0000-0000-0000-000000000002';

  if v_collected <> 45000
     or v_recorded_by is distinct from '17100000-0000-0000-0000-000000000001' then
    raise exception 'TEST 10 FAILED: the collection was not stored with the actor';
  end if;

  begin
    perform public.record_cod_collection(
      '77100000-0000-0000-0000-000000000002', 45000, now(), null
    );
  exception when sqlstate '23505' then
    v_blocked := true;
  end;

  if not v_blocked then
    raise exception 'TEST 10 FAILED: a collection was recorded twice';
  end if;
  raise notice 'TEST 10 PASSED: a short collection is stored once with its note and actor';
end $$;

set role authenticated;
set request.jwt.claim.sub = '17100000-0000-0000-0000-000000000001';
set request.jwt.claims = '{"sub":"17100000-0000-0000-0000-000000000001"}';
do $$
begin
  perform public.record_cod_collection(
    '77100000-0000-0000-0000-000000000001', 100000, now(), null
  );
  raise notice 'TEST 11 PASSED: a full collection is recorded';
end $$;

set role authenticated;
set request.jwt.claim.sub = '37100000-0000-0000-0000-000000000001';
set request.jwt.claims = '{"sub":"37100000-0000-0000-0000-000000000001"}';
do $$
begin
  perform public.record_cod_collection(
    '77100000-0000-0000-0000-000000000003', 20000, now(), null
  );
  raise notice 'TEST 12 PASSED: platform admin can record another shop''s cash';
end $$;

reset role;

insert into public.settlements (
  id, vendor_id, status, total_minor, paid_at, paid_amount_minor,
  transfer_method, transfer_reference, paid_by
) values (
  '87100000-0000-0000-0000-000000000001',
  '47100000-0000-0000-0000-000000000001',
  'paid',
  (select amount_minor from public.commission_entries
    where order_vendor_id = '77100000-0000-0000-0000-000000000001'),
  now(),
  (select amount_minor from public.commission_entries
    where order_vendor_id = '77100000-0000-0000-0000-000000000001'),
  'bank_transfer',
  'COD-TEST-REF',
  '37100000-0000-0000-0000-000000000001'
);

insert into public.settlement_lines (
  settlement_id, commission_entry_id, amount_minor
)
select
  '87100000-0000-0000-0000-000000000001',
  ce.id,
  ce.amount_minor
from public.commission_entries ce
where ce.order_vendor_id = '77100000-0000-0000-0000-000000000001';

set role authenticated;
set request.jwt.claim.sub = '17100000-0000-0000-0000-000000000001';
set request.jwt.claims = '{"sub":"17100000-0000-0000-0000-000000000001"}';
do $$
declare
  v_expected int;
  v_collected int;
  v_remitted int;
  v_held int;
  v_recon public.settlement_status;
begin
  select expected_cash_minor, collected_cash_minor, commission_remitted_minor,
         cash_held_minor
    into v_expected, v_collected, v_remitted, v_held
    from public.vendor_cod_balances
   where vendor_id = '47100000-0000-0000-0000-000000000001';

  if v_expected <> 155000 or v_collected <> 145000 then
    raise exception 'TEST 13 FAILED: balance cash is expected %, collected %', v_expected, v_collected;
  end if;

  if v_remitted <> 8000 or v_held <> 137000 then
    raise exception 'TEST 13 FAILED: balance remitted %, held %', v_remitted, v_held;
  end if;

  select settlement_status into v_recon
    from public.vendor_cod_reconciliation
   where order_vendor_id = '77100000-0000-0000-0000-000000000001';

  if v_recon is distinct from 'paid' then
    raise exception 'TEST 13 FAILED: reconciliation did not match the paid settlement';
  end if;
  raise notice 'TEST 13 PASSED: balances and settlement matching are correct';
end $$;

set role authenticated;
set request.jwt.claim.sub = '17100000-0000-0000-0000-000000000003';
set request.jwt.claims = '{"sub":"17100000-0000-0000-0000-000000000003"}';
do $$
declare
  v_count int;
begin
  select count(*) into v_count
    from public.vendor_cod_remittances
   where vendor_id = '47100000-0000-0000-0000-000000000001';

  if v_count <> 0 then
    raise exception 'TEST 14 FAILED: shop B saw shop A remittances';
  end if;
  raise notice 'TEST 14 PASSED: remittance history is shop-scoped';
end $$;

reset role;
rollback;
