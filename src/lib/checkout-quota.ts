export type CheckoutQuotaResult = "ok" | "limited" | "unavailable";

/**
 * Checkout rate limiting fails closed for guests and signed-in customers.
 * If the quota service cannot be reached, placing the order is refused rather
 * than silently bypassing the limit.
 */
export function checkoutQuotaError(
  quota: CheckoutQuotaResult,
  signedIn: boolean,
): string | null {
  if (quota === "ok") return null;
  if (quota === "limited") {
    return "Too many checkout attempts from this connection. Please wait a few minutes and try again.";
  }
  return signedIn
    ? "Checkout is temporarily unavailable. Please try again shortly."
    : "Guest checkout is temporarily unavailable. Please try again shortly.";
}
