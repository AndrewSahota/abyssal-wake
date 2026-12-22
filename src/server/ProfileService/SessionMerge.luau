--!strict
-- SessionMerge — the pure core of ProfileService's session-lock/reclaim
-- adoption and write-health seam. Extracted VERBATIM from
-- server/ProfileService/init.luau (same rules, same behavior; the moved
-- functions' contract comments carried over) so the deep-merge and
-- isWriteSuspended logic is unit-testable under Lune (pure Luau: no services,
-- no instances, no requires).
--
--  * deepCopy — the snapshot/copy primitive fireProfileSync, attemptWrite and
--    the merge below all build on.
--  * isArrayShaped / mergeInto — the C-4 remainder (Phase 1 PC2): reclaim no
--    longer wholesale-replaces session.data; it merges the store's copy INTO
--    the live tables in place, so dict-shaped references handed out via
--    getProfile survive — their CONTENT is adopted from the store.
--  * isWriteSuspended — the C1 audit fix #4 core: true EXACTLY while a session
--    is live (registered, unclosed) with lockLost set and its data not yet
--    reclaimed. While true, writes are suspended; money paths check it before
--    mutating (MonetizationService.processReceipt, EconomyService's
--    purchase/wage commits, Phase 1 PC2).

local SessionMerge = {}

--------------------------------------------------------------------------------
-- Types
--------------------------------------------------------------------------------

-- The lock-loss shape isWriteSuspended reads off a ProfileService Session.
export type SessionLockState = {
	closed: boolean, -- final save + release completed (or memory-mode session ended)
	lockLost: boolean, -- another server holds the lock; writes are blocked
}

--------------------------------------------------------------------------------
-- Helpers (verbatim moves from server/ProfileService/init.luau)
--------------------------------------------------------------------------------

function SessionMerge.deepCopy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for key, item in value do
		out[key] = SessionMerge.deepCopy(item)
	end
	return out
end

-- Array-shape heuristic for mergeInto. A table is ARRAY-shaped iff it is
-- non-empty and its raw key count equals #t — the classic "sequential 1..n
-- with no holes" test (a hole makes the raw count fall short of #t; any dict
-- key inflates it past #t). Empty tables count as dict-shaped: an empty
-- incoming dict then clears the existing keys in the removal pass (which is
-- exactly what replace-with-{} means), and an empty existing dict merges
-- trivially.
function SessionMerge.isArrayShaped(value: any): boolean
	if type(value) ~= "table" then
		return false
	end
	local count = 0
	for _ in value do
		count += 1
	end
	return count > 0 and count == #value
end

-- Merge `incoming` INTO `existing`, in place. Replaces the reclaim branch's
-- wholesale `session.data = sanitize(...)` assignment, which orphaned every
-- nested-table reference consumers hold (the C1 fix #4 hazard: the table
-- getProfile handed out was replaced, so held references went dead and
-- in-flight mutations never landed).
--
-- Merge rules:
--   * dict-shaped subtree (BOTH sides tables, NEITHER array-shaped): recurse
--     — the existing subtree's table IDENTITY is preserved, so a reference a
--     consumer held (profile.upgrades, profile.pity, profile.daily, ...) stays
--     live and now carries the adopted state.
--   * everything else — scalars, arrays (on either side; arrays replace
--     wholesale, never index-by-index), or a type mismatch — is replaced with
--     a deep copy of incoming's value. Array identity never mattered: sanitize
--     rebuilds every array wholesale on each load, and consumers re-read arrays
--     through getProfile rather than holding them across a reclaim.
--   * removal pass: every existing dict key incoming does not carry is
--     REMOVED. sanitizeProfile rebuilds the COMPLETE authoritative shape from
--     the stored copy (migrate backfills every v1/v2/v3 field, sanitize
--     re-coerces them), so there is no key incoming "never tracks" — absent
--     from incoming means the OTHER server deleted it, and keeping it would
--     resurrect stale state that our next save then clobbers the store back
--     with. The pass runs at every dict level of the recursion; clearing keys
--     mid-iteration is defined Lua behavior (the MonetizationService
--     weekly-marker sweep precedent).
--
-- After mergeInto(existing, incoming), existing's CONTENT equals incoming's
-- exactly — the adopt-authoritative-data semantics the old assignment had —
-- only the table identities differ, and the surviving dict subtrees keep
-- theirs.
function SessionMerge.mergeInto(existing: { [any]: any }, incoming: { [any]: any }): ()
	for key, incomingValue in incoming do
		local existingValue = existing[key]
		if
			type(incomingValue) == "table"
			and type(existingValue) == "table"
			and not SessionMerge.isArrayShaped(incomingValue)
			and not SessionMerge.isArrayShaped(existingValue)
		then
			SessionMerge.mergeInto(existingValue :: { [any]: any }, incomingValue :: { [any]: any })
		else
			-- Wholesale replace. The deep copy keeps session.data from sharing
			-- structure with the transient stored payload (sanitize's in-place
			-- coerced subtrees can alias the DataStore's deserialized copy).
			existing[key] = SessionMerge.deepCopy(incomingValue)
		end
	end
	for key in existing do
		if incoming[key] == nil then
			existing[key] = nil
		end
	end
end

--------------------------------------------------------------------------------
-- Write-health seam (C1 audit fix #4 pure core)
--------------------------------------------------------------------------------

-- True EXACTLY while a live session has lockLost set and its data has not yet
-- been reclaimed: every write is suspended while true. On reclaim the store's
-- copy is merged INTO the live session.data in place (mergeInto above) — the
-- nested dict tables getProfile handed out keep their identity, but their
-- content is adopted from the store, so in-place mutations made while this
-- read true never persist. getProfile's return behavior is unchanged; after a
-- successful reclaim this reads false again.
function SessionMerge.isWriteSuspended(state: SessionLockState?): boolean
	if state == nil then
		return false -- loading / after kick: no live session to write through
	end
	return not state.closed and state.lockLost
end

table.freeze(SessionMerge)
return SessionMerge
