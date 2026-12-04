"use client";

import { useActionState } from "react";

import { minorToEgpInput } from "@/lib/money";

import {
  recordCodCollection,
  type CodCollectionState,
} from "./cod-actions";

export function RecordCodCollectionForm({
  suborderId,
  vendorId,
  expectedMinor,
}: {
  suborderId: string;
  vendorId: string;
  expectedMinor: number;
}) {
  const [state, formAction, pending] = useActionState<
    CodCollectionState,
    FormData
  >(recordCodCollection, null);

  return (
    <form
      action={formAction}
      onSubmit={(event) => {
        const form = new FormData(event.currentTarget);
        const amount = String(form.get("amount") ?? "").trim();
        if (
          !window.confirm(
            `Confirm the shop collected ${amount || "this amount"} in cash for this delivery. This cannot be changed later.`,
          )
        ) {
          event.preventDefault();
        }
      }}
      className="mt-3 flex flex-col gap-3"
    >
      <input type="hidden" name="suborder_id" value={suborderId} />
      <input type="hidden" name="vendor" value={vendorId} />
      <label className="flex max-w-sm flex-col gap-1 text-sm">
        <span className="font-medium text-ink">Cash collected (EGP)</span>
        <input
          name="amount"
          type="text"
          inputMode="decimal"
          required
          defaultValue={minorToEgpInput(expectedMinor)}
          className="rounded-lg border border-line-strong bg-paper px-3 py-2 text-ink"
        />
        <span className="text-xs text-ink-mute">
          Pre-filled with the full COD amount. If the customer paid less, enter
          the amount received and explain why.
        </span>
      </label>
      <label className="flex flex-col gap-1 text-sm">
        <span className="font-medium text-ink">
          Note <span className="font-normal text-ink-mute">(required if short)</span>
        </span>
        <textarea
          name="note"
          rows={2}
          maxLength={500}
          className="rounded-lg border border-line-strong bg-paper px-3 py-2 text-sm text-ink"
        />
      </label>
      <button
        type="submit"
        disabled={pending || Boolean(state && "success" in state)}
        className="self-start rounded-full bg-berry px-5 py-2.5 text-sm font-semibold text-paper transition-colors hover:bg-berry-deep disabled:cursor-not-allowed disabled:opacity-60"
      >
        {pending ? "Recording." : "Record cash collected"}
      </button>
      {state && "error" in state ? (
        <p role="alert" className="text-sm text-danger">
          {state.error}
        </p>
      ) : state && "success" in state ? (
        <p
          role="status"
          className="rounded-xl border border-success/25 bg-success-soft px-3 py-2 text-sm text-ink"
        >
          {state.success}
        </p>
      ) : null}
    </form>
  );
}
