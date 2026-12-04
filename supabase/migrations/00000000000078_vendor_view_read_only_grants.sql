-- Hosted default privileges left the authenticated role with ALL privileges on
-- the vendor views created by migrations 76 and 77. Those migrations revoked
-- public/anon but not authenticated, so signed-in users could insert, update,
-- delete or truncate through the auto-updatable views (and still held
-- non-data privileges on the read-only ones).
--
-- Make every vendor projection read-only for signed-in users: remove every
-- authenticated privilege (including SELECT) and re-grant SELECT only.

revoke all privileges on
  public.vendor_order_summaries,
  public.vendor_order_details,
  public.vendor_cod_remittances,
  public.vendor_cod_balances,
  public.vendor_cod_reconciliation
from authenticated;

grant select on
  public.vendor_order_summaries,
  public.vendor_order_details,
  public.vendor_cod_remittances,
  public.vendor_cod_balances,
  public.vendor_cod_reconciliation
to authenticated;
