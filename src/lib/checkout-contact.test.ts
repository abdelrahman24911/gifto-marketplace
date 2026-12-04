import { describe, expect, it } from "vitest";

import { canPrefillAccountContact } from "./checkout-contact";

describe("canPrefillAccountContact", () => {
  it("pre-fills for an ordinary customer account", () => {
    expect(
      canPrefillAccountContact({
        isPlatformAdmin: false,
        membershipCount: 0,
      }),
    ).toBe(true);
  });

  it("does not pre-fill recipient contact for vendor members", () => {
    expect(
      canPrefillAccountContact({
        isPlatformAdmin: false,
        membershipCount: 1,
      }),
    ).toBe(false);
  });

  it("does not pre-fill recipient contact for platform admins", () => {
    expect(
      canPrefillAccountContact({
        isPlatformAdmin: true,
        membershipCount: 0,
      }),
    ).toBe(false);
  });
});
