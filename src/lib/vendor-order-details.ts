import type { PostgrestError, SupabaseClient } from "@supabase/supabase-js";

import type { Database } from "./supabase/database.types";

type ServerClient = SupabaseClient<Database>;

export type VendorOrderSummary =
  Database["public"]["Views"]["vendor_order_summaries"]["Row"];
export type VendorOrderDetail =
  Database["public"]["Views"]["vendor_order_details"]["Row"];

function uniqueOrderIds(orderIds: Array<string | null | undefined>): string[] {
  return [...new Set(orderIds.filter((id): id is string => Boolean(id)))];
}

export async function loadVendorOrderSummaries(
  supabase: ServerClient,
  orderIds: Array<string | null | undefined>,
): Promise<{ data: Map<string, VendorOrderSummary>; error: PostgrestError | null }> {
  const ids = uniqueOrderIds(orderIds);
  if (ids.length === 0) {
    return { data: new Map(), error: null };
  }

  const { data, error } = await supabase
    .from("vendor_order_summaries")
    .select("*")
    .in("id", ids);

  return {
    data: new Map((data ?? []).map((row) => [row.id, row])),
    error,
  };
}

export async function loadVendorOrderDetails(
  supabase: ServerClient,
  orderId: string,
): Promise<{ data: VendorOrderDetail | null; error: PostgrestError | null }> {
  const { data, error } = await supabase
    .from("vendor_order_details")
    .select("*")
    .eq("id", orderId)
    .maybeSingle();

  return { data: data ?? null, error };
}

export async function searchVendorOrderIds(
  supabase: ServerClient,
  vendorId: string,
  term: string,
): Promise<{ ids: string[]; error: PostgrestError | null }> {
  const { data, error } = await supabase.rpc("search_vendor_orders", {
    p_vendor_id: vendorId,
    p_term: term,
  });

  return { ids: data ?? [], error };
}
