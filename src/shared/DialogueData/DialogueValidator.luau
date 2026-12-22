--!strict
-- DialogueValidator — pure predicate/delta helpers over a ProfileData profile
-- for the headless NPC dialogue layer (SPEC-DIALOGUE-SYSTEM §3). Requires
-- ProfileData (script.Parent.Parent — the Shared sibling, the exact
-- ProfileSanitize/init.luau pattern) for the Profile TYPE only (type-position
-- usage); it never
-- mutates a profile and touches no services, no instances, no remotes.
-- DialogueService calls canExecuteChoice before ANY mutation, then applies
-- applyActionDeltas' returned deltas itself (server prunes emptied inventory
-- stacks — the array-shape rule, CONTRACT §1; this module only reports the
-- item delta, mirroring EconomyService's countHeld/consumeKeyItem seam).
--
-- SPEC §3 SIGNATURE AMENDMENT (C-23 claim record): the spec's
-- (profile, action) / (profile, choice, activeEventId) shapes cannot derive
-- the default completion flag "dlg:done:<npcId>:<actionId>" without the
-- npcId, so EVERY function here takes `npcId: string` as its second
-- parameter (isConditionMet carries it for signature uniformity across the
-- §3 family; it does not derive flag keys). Where a parameter exists only to
-- preserve the §3 shape (isConditionMet's npcId, applyActionDeltas's
-- profile) it is underscore-prefixed: deliberately unused, selene-clean.
--
-- Evaluation ORDER inside isConditionMet is fixed by spec §3 and the reason
-- strings below are the contract DialogueActionResult.reason carries on
-- failure; consumers match on them verbatim.

local ProfileData = require(script.Parent.Parent.ProfileData)
local Types = require(script.Parent.Types)

local Validator = {}

--------------------------------------------------------------------------------
-- Shared counting helper — held count across ALL treasureInventory stacks of
-- one itemId. Sanitize permits multiple entries of the same item and
-- IslandService's mergeTreasure keeps the array shape, so counting must not
-- assume one stack (mirrors EconomyService.countHeld, EconomyService
-- init.luau :268). No mutation.
--------------------------------------------------------------------------------

local function countHeld(profile: ProfileData.Profile, itemId: string): number
	local total = 0
	for _, stack in profile.treasureInventory do
		if stack.itemId == itemId then
			total += stack.count
		end
	end
	return total
end

-- The idempotency commit key for an action: an explicit grantFlag overrides
-- the default "dlg:done:<npcId>:<actionId>" derivation (spec §6 namespace).
-- ALWAYS returns a key — every DialogueReward gets a completion flag, even
-- when it carries no doubloons/consumedItem (applyActionDeltas returns it).
local function flagKeyFor(npcId: string, action: Types.DialogueReward): string
	return action.grantFlag or ("dlg:done:" .. npcId .. ":" .. action.id)
end

--------------------------------------------------------------------------------
-- isConditionMet — evaluates a DialogueCondition against a profile in the
-- spec's fixed order, returning (false, reason) on the FIRST failure and
-- (true, nil) when every present field passes. Absent fields (nil) are
-- skipped, not failed.
--------------------------------------------------------------------------------

function Validator.isConditionMet(
	profile: ProfileData.Profile,
	_npcId: string, -- §3 signature uniformity (see header); unused here
	condition: Types.DialogueCondition,
	activeEventId: string?
): (boolean, string?)
	-- requiredFlags: EVERY listed flag present in profile.questFlags.
	local requiredFlags = condition.requiredFlags
	if requiredFlags ~= nil then
		for _, flag in requiredFlags do
			if profile.questFlags[flag] ~= true then
				return false, "missing_flag"
			end
		end
	end

	-- forbiddenFlags: NONE of the listed flags may be present (this is how a
	-- completed one-shot choice is hidden — CUJ 3's re-open behavior).
	local forbiddenFlags = condition.forbiddenFlags
	if forbiddenFlags ~= nil then
		for _, flag in forbiddenFlags do
			if profile.questFlags[flag] == true then
				return false, "forbidden_flag"
			end
		end
	end

	-- minDoubloons: profile.doubloons >= n.
	if condition.minDoubloons ~= nil and profile.doubloons < condition.minDoubloons :: number then
		return false, "insufficient_doubloons"
	end

	-- requiredItem: count across ALL treasureInventory stacks >= count.
	if condition.requiredItem ~= nil then
		local requiredItem = condition.requiredItem :: { itemId: string, count: number }
		if countHeld(profile, requiredItem.itemId) < requiredItem.count then
			return false, "missing_item"
		end
	end

	-- requiredChart: profile.mapsOwned[chart] == true (CHART_CATALOG ids:
	-- desert_chart / jungle_chart / burnt_chart).
	if condition.requiredChart ~= nil and profile.mapsOwned[condition.requiredChart :: string] ~= true then
		return false, "missing_chart"
	end

	-- minBoatTier: profile.upgrades.boatTier >= n (tiers 1-5).
	if condition.minBoatTier ~= nil and profile.upgrades.boatTier < condition.minBoatTier :: number then
		return false, "boat_tier"
	end

	-- activeEventId: the condition's event id, if set, must equal the
	-- activeEventId the service passes in (LiveOpsConfig ids only).
	if condition.activeEventId ~= nil and condition.activeEventId ~= activeEventId then
		return false, "event_mismatch"
	end

	return true, nil
end

--------------------------------------------------------------------------------
-- canExecuteAction — idempotency + affordability for one action's payload,
-- independent of any choice (spec §3). Keeps the spec's boolean+reason
-- tuple; the derived flagKey is computed by applyActionDeltas, not returned
-- here.
--------------------------------------------------------------------------------

function Validator.canExecuteAction(
	profile: ProfileData.Profile,
	npcId: string,
	action: Types.DialogueReward
): (boolean, string?)
	-- Idempotency FIRST: the derived (or explicit) completion flag rejects a
	-- repeat before any affordability check — one-shot semantics (CUJ 3).
	local flagKey = flagKeyFor(npcId, action)
	if profile.questFlags[flagKey] == true then
		return false, "already_done"
	end

	-- Consumed item: held count across stacks must cover the cost.
	if action.consumedItem ~= nil then
		local consumedItem = action.consumedItem :: { itemId: string, count: number }
		if countHeld(profile, consumedItem.itemId) < consumedItem.count then
			return false, "insufficient_item"
		end
	end

	return true, nil
end

--------------------------------------------------------------------------------
-- canExecuteChoice — the atomic combine DialogueService gates mutations on:
-- condition first (isConditionMet), then action (canExecuteAction). First
-- failure wins; both passing is required before ANY delta is applied.
--------------------------------------------------------------------------------

function Validator.canExecuteChoice(
	profile: ProfileData.Profile,
	npcId: string,
	choice: Types.DialogueChoice,
	activeEventId: string?
): (boolean, string?)
	if choice.condition ~= nil then
		local ok, reason =
			Validator.isConditionMet(profile, npcId, choice.condition :: Types.DialogueCondition, activeEventId)
		if not ok then
			return false, reason
		end
	end

	if choice.action ~= nil then
		local ok, reason = Validator.canExecuteAction(profile, npcId, choice.action :: Types.DialogueReward)
		if not ok then
			return false, reason
		end
	end

	return true, nil
end

--------------------------------------------------------------------------------
-- applyActionDeltas — the pure delta report DialogueService applies after a
-- successful canExecuteChoice: (doubloonsDelta, consumedItem, flagKey).
-- doubloonsDelta defaults to 0; consumedItem echoes the cost (the SERVER
-- removes it and prunes a stack whose count drops to 0 — array-shape rule,
-- CONTRACT §1); flagKey is ALWAYS derived (grantFlag override or
-- "dlg:done:<npcId>:<id>") — it is the idempotency commit key the service
-- writes as questFlags[flagKey] = true.
--------------------------------------------------------------------------------

function Validator.applyActionDeltas(
	_profile: ProfileData.Profile, -- §3 shape (see header); the report is pure
	npcId: string,
	action: Types.DialogueReward
): (number, { itemId: string, count: number }?, string)
	local doubloonsDelta = action.doubloons or 0
	local consumedItem = action.consumedItem
	local flagKey = flagKeyFor(npcId, action)
	return doubloonsDelta, consumedItem, flagKey
end

table.freeze(Validator)

return Validator
