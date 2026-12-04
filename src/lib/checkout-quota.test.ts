import { describe, expect, it } from "vitest";

import { checkoutQuotaError } from "./checkout-quota";

describe("checkoutQuotaError", () => {
  it("allows checkout when the quota is available", () => {
    expect(checkoutQuotaError("ok", false)).toBeNull();
    expect(checkoutQuotaError("ok", true)).toBeNull();
  });

  it("refuses a genuinely limited checkout for guests and signed-in users", () => {
    expect(checkoutQuotaError("limited", false)).toContain("Too many checkout");
    expect(checkoutQuotaError("limited", true)).toContain("Too many checkout");
  });

  it("fails closed for signed-in users when the quota service is unavailable", () => {
    expect(checkoutQuotaError("unavailable", true)).toContain(
      "temporarily unavailable",
    );
  });

  it("keeps the guest-specific unavailable message when the quota service fails", () => {
    expect(checkoutQuotaError("unavailable", false)).toContain("Guest checkout");
  });
});
