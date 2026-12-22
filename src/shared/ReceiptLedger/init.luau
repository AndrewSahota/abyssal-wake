--!strict
-- ReceiptLedger — the §8.5 step 4 receipt-ledger primitives (SPEC-M4-M5-
-- LiveOps §8.5; CONTRACT §3.2). F1 extraction #10: the append primitive is
-- MonetizationService's appendReceipt logic moved out (table.insert + keep
-- the last cap entries), and contains is the shape of its processReceipt
-- idempotency scan (§8.5 step 2, col 2). Zero behavior change: the same
-- writes, the same linear compare.
--
-- Semantics — EXACTLY as the inline code this module replaces:
--   * append keeps the LAST `cap` ReceiptIds: while the ledger is at/over
--     the cap the OLDEST entry is dropped from the front, then the new id
--     goes on the end. Newest kept, oldest dropped at the cap; entries are
--     NEVER deduped here — the idempotency scan is upstream
--     (MonetizationService.processReceipt §8.5 step 2), so a duplicate
--     append would never be reached on the live path anyway.
--   * contains is the linear exact-equality scan the §8.5 step 2
--     idempotency compare uses: true iff the ReceiptId is present.
--
-- Pure + frozen like the other dependency-free Shared modules: no services,
-- no instances, no requires. The CAP is NOT restated here — callers consume
-- ProductCatalog.RECEIPT_LEDGER_CAP verbatim (MonetizationService and
-- ProfileSanitize both do), keeping the frozen catalog the single source.

local ReceiptLedger = {}

-- §8.5 step 4: keep the LAST `cap` receipts. Mutates `ledger` in place
-- (MonetizationService's appendReceipt wrote through the profile's ledger
-- array exactly this way) — nothing is returned, nothing is copied. A
-- non-positive or non-integer cap is a caller bug, not runtime state: a
-- non-positive cap could never satisfy the trim loop (table.remove on an
-- already-empty ledger leaves #ledger at 0, still >= cap) and would hang
-- forever, and a fractional cap silently exceeds the bound (the trim loop
-- stops while #ledger < cap even though #ledger > math.floor(cap), so the
-- ledger grows past the caller's cap with no signal) — append errors up
-- front for both instead of looping or over-running.
function ReceiptLedger.append(ledger: { string }, receiptId: string, cap: number): ()
	if cap <= 0 or cap % 1 ~= 0 then
		error("ReceiptLedger.append: cap must be a positive integer, got " .. tostring(cap), 2)
	end
	while #ledger >= cap do
		table.remove(ledger, 1)
	end
	table.insert(ledger, receiptId)
end

-- The §8.5 step 2 idempotency scan's compare shape: exact string equality
-- against every stored id, in ledger order (oldest first).
function ReceiptLedger.contains(ledger: { string }, receiptId: string): boolean
	for _, priorReceiptId in ledger do
		if priorReceiptId == receiptId then
			return true
		end
	end
	return false
end

table.freeze(ReceiptLedger)
return ReceiptLedger
