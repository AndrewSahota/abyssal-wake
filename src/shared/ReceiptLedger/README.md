# ReceiptLedger

## Overview
Pure Shared array primitives for idempotency tracking and bounded receipt history management in player profiles (SPEC-M4-M5-LiveOps §8.5; CONTRACT §3.2). Powers marketplace purchase deduplication and bounded FIFO eviction without external dependencies.

## Interface
- `ReceiptLedger.append(ledger: { string }, receiptId: string, cap: number): ()`: In-place FIFO append appending new receipt IDs while evicting the oldest entries from index 1 when exceeding `cap`.
- `ReceiptLedger.contains(ledger: { string }, receiptId: string): boolean`: Linear exact string comparison checking whether a receipt ID exists within the ledger.

## Invariants
- Bounded Capacity Law: Preserves at most `cap` elements (typically `ProductCatalog.RECEIPT_LEDGER_CAP` = 512). If `#ledger >= cap`, removes from the front (`table.remove(ledger, 1)`) before inserting at the tail, ensuring bounded DataStore size (~20 KB).
- Positive Cap Validation: `append` throws an immediate error if `cap <= 0`, preventing infinite trim loops on empty ledgers.
- Idempotent Processing: `contains` verifies prior receipt processing via exact string match, protecting purchase paths against duplicate grants.
- In-Place Mutation: `append` operates directly on the caller-provided array without copying or allocating new wrapper tables.
- Pure and Frozen: Zero service dependencies; module table is protected via `table.freeze`.

## Side Effects
- `ReceiptLedger.append` mutates the provided `ledger` array in-place.
- `ReceiptLedger.contains` has no side effects (read-only scan).

## Verification
- Run: `lune run src/tests/run.luau`
