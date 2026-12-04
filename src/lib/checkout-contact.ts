/**
 * Account name, phone and email describe the signed-in customer, not
 * necessarily the gift recipient. Vendor members and platform admins may be
 * placing orders on behalf of someone else, so only ordinary customer accounts
 * may pre-fill those fields from their own profile/account.
 */
export function canPrefillAccountContact(account: {
  isPlatformAdmin: boolean;
  membershipCount: number;
}): boolean {
  return !account.isPlatformAdmin && account.membershipCount === 0;
}
