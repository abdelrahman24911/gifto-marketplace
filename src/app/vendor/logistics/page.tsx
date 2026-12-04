import Link from "next/link";
import { redirect } from "next/navigation";

import { Pagination } from "@/components/pagination";
import {
  BUSINESS_TIME_ZONE,
  businessDateFromKey,
  startOfBusinessDay,
  startOfBusinessDayOffset,
} from "@/lib/business-time";
import {
  courierLikePattern,
  normalizeCourierSearch,
} from "@/lib/logistics-search";
import {
  DEFAULT_PAGE_SIZE,
  clampPage,
  pageWindow,
  parsePage,
} from "@/lib/pagination";
import { requireVendorRole } from "@/lib/vendor";
import { loadVendorOrderSummaries } from "@/lib/vendor-order-details";

import { VendorEmpty, VendorPageHeader } from "../ui";

export const metadata = { title: "Logistics - Gifto" };

function formatDateTime(value: string) {
  return new Date(value).toLocaleString("en-GB", {
    dateStyle: "medium",
    timeStyle: "short",
    timeZone: BUSINESS_TIME_ZONE,
  });
}

function logisticsHref(
  vendorId: string,
  courier = "",
  date = "",
  page = 1,
) {
  const params = new URLSearchParams({ vendor: vendorId });
  if (courier) params.set("courier", courier);
  if (date) params.set("date", date);
  if (page > 1) params.set("page", String(page));
  return `/vendor/logistics?${params.toString()}`;
}

export default async function VendorLogisticsPage({
  searchParams,
}: {
  searchParams: Promise<{
    vendor?: string;
    courier?: string;
    date?: string;
    page?: string;
  }>;
}) {
  const {
    vendor,
    courier: courierParam,
    date: dateParam,
    page: pageParam,
  } = await searchParams;
  const { supabase, access } = await requireVendorRole(vendor);

  // Escape LIKE metacharacters so "%" and "_" match literally.
  const courier = normalizeCourierSearch(courierParam);
  const courierPattern = courierLikePattern(courierParam);
  const dateParts = businessDateFromKey(dateParam ?? "");
  const dateKey = dateParts
    ? `${String(dateParts.year).padStart(4, "0")}-${String(dateParts.month).padStart(2, "0")}-${String(dateParts.day).padStart(2, "0")}`
    : "";
  const requestedPage = parsePage(pageParam);
  const range = pageWindow(requestedPage);

  // A suborder joins this list when the shop records a courier and tracking
  // reference at handover. Delivered suborders keep that handover record.
  let listQuery = supabase
    .from("order_vendors")
    .select(
      "id, order_id, status, courier_name, tracking_ref, shipped_at, handed_over_at, delivered_at",
      { count: "exact" },
    )
    .eq("vendor_id", access.vendorId)
    .in("status", ["shipped", "delivered"])
    .not("courier_name", "is", null);

  if (courierPattern) {
    listQuery = listQuery.ilike("courier_name", courierPattern);
  }

  if (dateParts) {
    const dayStart = startOfBusinessDay(
      new Date(Date.UTC(dateParts.year, dateParts.month - 1, dateParts.day)),
    );
    const dayEnd = startOfBusinessDayOffset(dayStart, -1);
    listQuery = listQuery
      .gte("shipped_at", dayStart.toISOString())
      .lt("shipped_at", dayEnd.toISOString());
  }

  const listResult = await listQuery
    .order("shipped_at", { ascending: false })
    .order("id", { ascending: false })
    .range(range.from, range.to);

  const total = listResult.count ?? 0;
  const currentPage = clampPage(requestedPage, total);

  if (requestedPage > 1 && currentPage !== requestedPage) {
    redirect(logisticsHref(access.vendorId, courier, dateKey, currentPage));
  }

  const rows = listResult.data ?? [];
  const orderSummaries = await loadVendorOrderSummaries(
    supabase,
    rows.map((row) => row.order_id),
  );

  return (
    <div className="w-full">
      <VendorPageHeader
        eyebrow="Shop management"
        title="Logistics"
        description="Shipped and delivered shop lines with the courier handover record. Couriers are recorded by the shop at shipment; Gifto has no live tracking integration."
      />

      <section className="mt-8">
        <form
          action="/vendor/logistics"
          method="get"
          className="flex flex-wrap items-center gap-2"
        >
          <input type="hidden" name="vendor" value={access.vendorId} />
          <label htmlFor="vendor-logistics-courier" className="sr-only">
            Filter by courier
          </label>
          <input
            id="vendor-logistics-courier"
            name="courier"
            type="search"
            defaultValue={courier}
            maxLength={80}
            placeholder="Courier name"
            className="w-full min-w-0 rounded-full border border-line-strong bg-paper px-4 py-2 text-sm text-ink sm:w-64"
          />
          <label htmlFor="vendor-logistics-date" className="sr-only">
            Filter by shipped date
          </label>
          <input
            id="vendor-logistics-date"
            name="date"
            type="date"
            defaultValue={dateKey}
            className="rounded-full border border-line-strong bg-paper px-4 py-2 text-sm text-ink"
          />
          <button
            type="submit"
            className="rounded-full bg-berry px-4 py-2 text-sm font-semibold text-paper transition-colors hover:bg-berry-deep"
          >
            Filter
          </button>
          {courier || dateKey ? (
            <Link
              href={logisticsHref(access.vendorId)}
              className="text-xs font-medium text-berry hover:text-berry-deep"
            >
              Clear filters
            </Link>
          ) : null}
        </form>

        {listResult.error || orderSummaries.error ? (
          <div className="mt-6">
            <p className="rounded-xl border border-danger/25 bg-danger-soft px-4 py-3 text-sm text-ink">
              The logistics list could not be loaded.
            </p>
          </div>
        ) : rows.length === 0 ? (
          <div className="mt-6">
            <VendorEmpty title="No shipped suborders">
              Nothing has been handed to a courier yet, or nothing matches the
              current filters.
            </VendorEmpty>
          </div>
        ) : (
          <div className="mt-6 overflow-x-auto rounded-2xl border border-line bg-paper">
            <table className="w-full min-w-[640px] text-left text-sm">
              <thead>
                <tr className="border-b border-line text-xs uppercase tracking-wide text-ink-soft">
                  <th scope="col" className="px-4 py-3">
                    Order
                  </th>
                  <th scope="col" className="px-4 py-3">
                    Courier
                  </th>
                  <th scope="col" className="px-4 py-3">
                    Tracking
                  </th>
                  <th scope="col" className="px-4 py-3">
                    Handed over
                  </th>
                  <th scope="col" className="px-4 py-3">
                    Status
                  </th>
                </tr>
              </thead>
              <tbody>
                {rows.map((row) => {
                  const orderRef = orderSummaries.data.get(
                    row.order_id,
                  )?.public_reference;
                  return (
                    <tr key={row.id} className="border-b border-line last:border-0">
                      <td className="px-4 py-3">
                        {orderRef ? (
                          <Link
                            href={`/vendor/orders/${row.id}?vendor=${access.vendorId}`}
                            className="font-medium text-berry hover:text-berry-deep"
                          >
                            {orderRef}
                          </Link>
                        ) : (
                          "-"
                        )}
                      </td>
                      <td className="px-4 py-3">{row.courier_name ?? "-"}</td>
                      <td className="px-4 py-3 font-mono text-xs">
                        {row.tracking_ref ?? "-"}
                      </td>
                      <td className="px-4 py-3">
                        {row.handed_over_at
                          ? formatDateTime(row.handed_over_at)
                          : row.shipped_at
                            ? formatDateTime(row.shipped_at)
                            : "-"}
                      </td>
                      <td className="px-4 py-3 capitalize">{row.status}</td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}

        <Pagination
          page={currentPage}
          total={total}
          pageSize={DEFAULT_PAGE_SIZE}
          label="Logistics pages"
          buildHref={(page) =>
            logisticsHref(access.vendorId, courier, dateKey, page)
          }
        />
      </section>
    </div>
  );
}
