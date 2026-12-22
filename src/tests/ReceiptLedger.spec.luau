--!strict
-- ReceiptLedger spec (src/shared/ReceiptLedger/init.luau).
-- Pure-Luau module: required directly by Lune.
--
-- Every assertion is derived from the primitives the module exports and the
-- inline code they replace (MonetizationService.appendReceipt's
-- table.insert + keep-the-last-cap writes; processReceipt's §8.5 step 2
-- linear exact-equality scan). The cap under test is ProductCatalog's frozen
-- RECEIPT_LEDGER_CAP — the constant MonetizationService (the server
-- consumer) passes into append verbatim; ProfileSanitize consumes the same
-- constant as a Shared trim-loop cap, not a pass-in.

local ProductCatalog = require("../shared/ProductCatalog")
local ReceiptLedger = require("../shared/ReceiptLedger")

return function()
	describe("append", function()
		it("grows the ledger by one per receipt, in arrival order", function()
			local ledger = {}
			ReceiptLedger.append(ledger, "r1", 8)
			expect(#ledger).to.equal(1)
			expect(ledger[1]).to.equal("r1")
			ReceiptLedger.append(ledger, "r2", 8)
			ReceiptLedger.append(ledger, "r3", 8)
			expect(#ledger).to.equal(3)
			expect(ledger[1]).to.equal("r1")
			expect(ledger[2]).to.equal("r2")
			expect(ledger[3]).to.equal("r3")
		end)

		it("caps at cap, keeping the NEWEST ids and dropping the oldest", function()
			local ledger = {}
			for i = 1, 6 do
				ReceiptLedger.append(ledger, "receipt" .. tostring(i), 4)
			end
			-- 6 receipts through a 4-slot ledger: receipt1/receipt2 dropped.
			expect(#ledger).to.equal(4)
			expect(ledger[1]).to.equal("receipt3")
			expect(ledger[2]).to.equal("receipt4")
			expect(ledger[3]).to.equal("receipt5")
			expect(ledger[4]).to.equal("receipt6")
		end)

		it("keeps exactly cap entries once the cap is reached (steady state)", function()
			local ledger = {}
			for i = 1, 20 do
				ReceiptLedger.append(ledger, "r" .. tostring(i), 3)
			end
			expect(#ledger).to.equal(3)
			expect(ledger[1]).to.equal("r18")
			expect(ledger[2]).to.equal("r19")
			expect(ledger[3]).to.equal("r20")
		end)

		it("errors on a non-positive cap instead of hanging the trim loop", function()
			-- cap <= 0 is a caller bug (no live consumer passes one), and the
			-- trim loop could never satisfy it: table.remove on an
			-- already-empty ledger leaves #ledger at 0, still >= cap. append
			-- rejects it up front and writes nothing.
			local ledger = {}
			expect(pcall(ReceiptLedger.append, ledger, "r1", 0)).to.equal(false)
			expect(pcall(ReceiptLedger.append, ledger, "r1", -1)).to.equal(false)
			expect(#ledger).to.equal(0)
		end)

		it("errors on a non-integer cap instead of silently exceeding the bound", function()
			-- A fractional cap cannot bound the ledger: with cap 2.5 the trim
			-- loop stops while #ledger == 2 (#ledger >= 2.5 is false) and the
			-- append pushes it to 3 — the ledger exceeds the caller's cap, a
			-- bounds violation with no signal. A non-integer cap is a caller
			-- bug exactly like a non-positive one: error up front, write
			-- nothing.
			local ledger = {}
			expect(pcall(ReceiptLedger.append, ledger, "r1", 2.5)).to.equal(false)
			expect(pcall(ReceiptLedger.append, ledger, "r1", 0.5)).to.equal(false)
			expect(#ledger).to.equal(0)
		end)

		it("keeps exactly one entry when cap is 1 (newest only, evicted id stops containing)", function()
			local ledger = {}
			ReceiptLedger.append(ledger, "first", 1)
			expect(#ledger).to.equal(1)
			ReceiptLedger.append(ledger, "second", 1)
			expect(#ledger).to.equal(1)
			expect(ledger[1]).to.equal("second")
			expect(ReceiptLedger.contains(ledger, "first")).to.equal(false)
			expect(ReceiptLedger.contains(ledger, "second")).to.equal(true)
		end)

		it("appends onto an empty ledger without touching anything else", function()
			local ledger = {}
			ReceiptLedger.append(ledger, "first", 4)
			expect(#ledger).to.equal(1)
			expect(ledger[1]).to.equal("first")
		end)

		it("honors the exact ProductCatalog.RECEIPT_LEDGER_CAP constant", function()
			local cap = ProductCatalog.RECEIPT_LEDGER_CAP
			expect(cap).to.equal(512)
			local ledger = {}
			-- Overfill past the cap; the ledger must hold exactly cap entries
			-- with the newest ones surviving in order.
			for i = 1, cap + 3 do
				ReceiptLedger.append(ledger, "receipt" .. tostring(i), cap)
			end
			expect(#ledger).to.equal(cap)
			-- cap+3 appends through a cap-slot ledger drop the first 3 ids:
			-- the window is receipt4 .. receipt(cap+3).
			expect(ledger[1]).to.equal("receipt4")
			expect(ledger[cap]).to.equal("receipt" .. tostring(cap + 3))
		end)
	end)

	describe("contains", function()
		it("finds a stored receipt id (exact string equality)", function()
			local ledger = { "receiptA", "receiptB", "receiptC" }
			expect(ReceiptLedger.contains(ledger, "receiptA")).to.equal(true)
			expect(ReceiptLedger.contains(ledger, "receiptB")).to.equal(true)
			expect(ReceiptLedger.contains(ledger, "receiptC")).to.equal(true)
		end)

		it("rejects an id that is not in the ledger", function()
			local ledger = { "receiptA", "receiptB" }
			expect(ReceiptLedger.contains(ledger, "receiptD")).to.equal(false)
		end)

		it("never matches a different id by prefix or case (exact compare)", function()
			local ledger = { "receiptA" }
			expect(ReceiptLedger.contains(ledger, "receiptAB")).to.equal(false)
			expect(ReceiptLedger.contains(ledger, "receipta")).to.equal(false)
		end)

		it("returns false on an empty ledger", function()
			expect(ReceiptLedger.contains({}, "anything")).to.equal(false)
		end)

		it("stops containing an id once the cap evicts it", function()
			local cap = ProductCatalog.RECEIPT_LEDGER_CAP
			local ledger = {}
			ReceiptLedger.append(ledger, "oldest", 4)
			ReceiptLedger.append(ledger, "mid", 4)
			-- Filling with cap entries evicts from the FRONT: by the time the
			-- last filler lands, both early ids have been dropped off the head
			-- and the ledger holds exactly the cap fillers.
			for i = 1, cap do
				ReceiptLedger.append(ledger, "filler" .. tostring(i), cap)
			end
			expect(ReceiptLedger.contains(ledger, "oldest")).to.equal(false)
			expect(ReceiptLedger.contains(ledger, "mid")).to.equal(false)
			expect(ReceiptLedger.contains(ledger, "filler" .. tostring(cap))).to.equal(true)
			expect(#ledger).to.equal(cap)
		end)
	end)

	describe("shape", function()
		it("is a frozen module exposing exactly the two primitives", function()
			expect(table.isfrozen(ReceiptLedger)).to.equal(true)
			expect(type(ReceiptLedger.append)).to.equal("function")
			expect(type(ReceiptLedger.contains)).to.equal("function")
		end)

		it("mutates the caller's ledger in place (no copy, no return table)", function()
			local ledger = {}
			local result = ReceiptLedger.append(ledger, "r1", 4)
			expect(result).never.to.be.ok()
			expect(#ledger).to.equal(1)
		end)
	end)
end
