-- AdminUsers spec (src/shared/AdminUsers/init.luau).
-- Pure-Luau module: required directly by Lune.
--
-- The module is the #17 admin pin's single source (C-19 extraction task,
-- 2026-11-14): 5 call sites across 4 files consume isAdminUserId. The pin
-- itself must never drift — these assertions hold the constant, the scan
-- semantics, and the frozen shape. The per-site developer disjuncts
-- (game.CreatorId / RunService:IsStudio) stay at the call sites by design
-- (see the module header) and are NOT tested here — they belong to their
-- services' own behavior.

local AdminUsers = require("../shared/AdminUsers")

return function()
	describe("isAdminUserId", function()
		it("accepts exactly the pinned admin UserId (MaxGalaxy555 = 971637216)", function()
			expect(AdminUsers.isAdminUserId(971637216)).to.equal(true)
		end)

		it("rejects every other UserId, including plausible neighbors", function()
			expect(AdminUsers.isAdminUserId(0)).to.equal(false)
			expect(AdminUsers.isAdminUserId(1)).to.equal(false)
			expect(AdminUsers.isAdminUserId(971637215)).to.equal(false)
			expect(AdminUsers.isAdminUserId(971637217)).to.equal(false)
			expect(AdminUsers.isAdminUserId(-971637216)).to.equal(false)
		end)
	end)

	describe("module shape", function()
		it("exposes exactly the pin list and the scan", function()
			expect(type(AdminUsers.ADMIN_USER_IDS)).to.equal("table")
			expect(type(AdminUsers.isAdminUserId)).to.equal("function")
		end)

		it("is frozen — writes to the module or the pin list error", function()
			expect(pcall(function()
				AdminUsers.newField = true
			end)).to.equal(false)
			expect(pcall(function()
				AdminUsers.ADMIN_USER_IDS[1] = 0
			end)).to.equal(false)
		end)

		it("pins exactly one admin — a co-admin is a deliberate one-row change", function()
			expect(#AdminUsers.ADMIN_USER_IDS).to.equal(1)
			expect(AdminUsers.ADMIN_USER_IDS[1]).to.equal(971637216)
		end)
	end)
end
