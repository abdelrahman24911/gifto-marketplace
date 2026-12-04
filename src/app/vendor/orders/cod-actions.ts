"use server";

import { revalidatePath } from "next/cache";

import { parseEgpToMinor } from "@/lib/money";
import { checkMutationQuota } from "@/lib/rate-limit";
import { requireVendorRole } from "@/lib/vendor";

export type CodCollectionState =
  | { error: string; attempt: number }
  | { success: string; attempt: number }
  | null;

function collectionError(code: string | undefined) {
  switch (code) {
    case "23505":
      return "COD cash was already recorded for this order line.";
    case "22023":
      return "Enter an amount up to the expected cash and add a note if it is short.";
    case "22001":
      return "The cash note must be 500 characters or fewer.";
    case "42501":
      return "Only shop owners, managers or administrators can record COD cash.";
    case "P0002":
      return "This order line has no COD cash record. Refresh and try again.";
    default:
      return "The cash record could not be saved. Refresh and try again.";
  }
}

export async function recordCodCollection(
  prev: CodCollectionState,
  formData: FormData,
): Promise<CodCollectionState> {
  const attempt =
    (prev && typeof prev.attempt === "number" ? prev.attempt : 0) + 1;

  const suborderId = String(formData.get("suborder_id") ?? "").trim();
  const amountMinor = parseEgpToMinor(
    String(formData.get("amount") ?? "").trim(),
  );
  const note = String(formData.get("note") ?? "").trim();

  if (!suborderId) return { error: "Missing order line id.", attempt };
  if (amountMinor === null) {
    return { error: "Enter a valid cash amount in EGP.", attempt };
  }
  if (note.length > 500) {
    return { error: "The cash note must be 500 characters or fewer.", attempt };
  }

  const { supabase, canManage, user } = await requireVendorRole(
    formData.get("vendor") as string | null,
    { verifyWithAuthServer: true },
  );

  if (!canManage) {
    return {
      error: "Only shop owners and managers can record COD cash.",
      attempt,
    };
  }

  const quotaError = await checkMutationQuota("vendor", user.id);
  if (quotaError) return { error: quotaError, attempt };

  const { error } = await supabase.rpc("record_cod_collection", {
    p_order_vendor_id: suborderId,
    p_amount_minor: amountMinor,
    p_collected_at: new Date().toISOString(),
    p_note: note || null,
  });

  if (error) return { error: collectionError(error.code), attempt };

  revalidatePath("/vendor/orders");
  revalidatePath(`/vendor/orders/${suborderId}`);
  revalidatePath("/vendor/finance");

  return {
    success: "COD cash recorded for this order line.",
    attempt,
  };
}
