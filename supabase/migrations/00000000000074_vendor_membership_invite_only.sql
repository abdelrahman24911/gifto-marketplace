-- P1-4 / N-2: vendor memberships are created only by invitation acceptance.
--
-- Migration 15 let an active owner insert directly into vendor_members, which
-- bypassed the invitation table entirely. The invitation RPC is SECURITY
-- DEFINER (and create_vendor_for_owner runs as service role), so both keep
-- working without a direct INSERT policy for owners.

drop policy if exists "vendor_members: owner manage" on public.vendor_members;

drop policy if exists "vendor_members: platform admin insert" on public.vendor_members;
create policy "vendor_members: platform admin insert"
  on public.vendor_members for insert
  with check (public.is_platform_admin());
