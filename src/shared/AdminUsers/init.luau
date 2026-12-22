--!strict
-- AdminUsers — the single source for the admin-account pin (issue #17,
-- resolved 2026-11-11 in C-19; extraction task deferred from the 2026-11-13
-- polish cycle). The UserId literal was pinned at 5 call sites across 4
-- files (DevCommandService, IslandService ×2, ProfileService,
-- DevGuiController); every site now consumes isAdminUserId here instead, so
-- a future co-admin is a one-row change, not a 5-site sweep.
--
-- Semantics — exactly what the extracted sites did:
--   * isAdminUserId is the pinned-UserId test ONLY. The per-site developer
--     disjuncts stay at the call sites on purpose: the server chokepoints
--     additionally accept game.CreatorId (game owner) and the client menu /
--     DevCommandService also accept RunService:IsStudio(), while the admin
--     bypass paths in ProfileService/IslandService do NOT accept IsStudio
--     (a Studio test session must not silently grant the 999k/piracy bypass
--     profile). Folding those disjuncts in here would change behavior — this
--     extraction is byte-for-byte mechanical.
--
-- Pure + frozen like the other dependency-free Shared modules: no services,
-- no instances, no requires (game.CreatorId is read by the CALLER, not here).

local AdminUsers = {}

-- MaxGalaxy555 = UserId 971637216 (users.roblox.com, checked 2026-11-11).
-- Pin the UserId, never the display name — usernames are renameable.
AdminUsers.ADMIN_USER_IDS = { 971637216 }

-- The pinned-UserId scan the 5 extracted sites used (linear, exact match —
-- the list is 1 entry; a table map is not worth the shape).
function AdminUsers.isAdminUserId(userId: number): boolean
	for _, adminId in AdminUsers.ADMIN_USER_IDS do
		if adminId == userId then
			return true
		end
	end
	return false
end

table.freeze(AdminUsers.ADMIN_USER_IDS)
table.freeze(AdminUsers)
return AdminUsers
