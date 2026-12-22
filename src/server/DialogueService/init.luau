--!strict
-- DialogueService — the M6 NPC dialogue authority layer (SPEC-DIALOGUE-SYSTEM
-- §4 execution flow, run in the exact listed order on every request).
--
-- SEQUENCING (C-22): this service ships DORMANT. main.server.lua is held by
-- Claim C-22, so nothing requires this module yet and the DialogueAction /
-- DialogueActionResult remotes do not exist until C-22's staged wiring lands
-- (REMOTE_NAMES rows + the "16. Dialogue" require block — the exact staged
-- diff lives in server/DialogueService/README.md). init() fetches remotes
-- with a BOUNDED WaitForChild and nil-guards a miss (warn + no connection —
-- the DevCommandService pattern), so even a premature require can never hang
-- boot; init() is re-fetchable for the post-C-22 wiring call.
--
-- STATELESS AUTHORITY (Alternative A — a server-tracked conversation cursor —
-- is REJECTED): the server intentionally does NOT track which node a player
-- is on. Spec §2 "The Problem" + the §4 note: a client-tracked node cursor is
-- spoofable, and a server-tracked one adds per-player session state for zero
-- security gain. Instead every request names (npcId, choiceId) and the
-- choice's own condition + action carry ALL the authority: each request is
-- re-validated from scratch against the shared DialogueData contract. Choice
-- ids are unique per NPC (aggregator invariant, §3), so the stateless lookup
-- by id is unambiguous.
--
-- THE CHOKEPOINT (spec Risk #2 — the prerequisite bypass exploit): NO profile
-- mutation happens before DialogueValidator.canExecuteChoice passes (§4 step
-- 8). Rate gate → arg types → write health → spatial bounding → lookup →
-- validator → deltas, in that order, on every request.
--
-- §3.3 COVENANT: ProfileService.fireSync strictly precedes DoubloonDelta on
-- any currency-modifying path (CONTRACT §3.3). This is the EconomyService
-- commitSpend order (init.luau :320-327) — fireSync FIRST, delta SECOND;
-- the order is load-bearing. DoubloonDelta's source is the frozen
-- ProfileData.DOUBLOON_SOURCES.dialogueReward.id constant, never a raw
-- string (§11.3 rule 4).
--
-- NO forceSave here (deliberate): quest-scale flag / inventory / reward
-- writes ride the session's autosave + release saves like every other
-- quest-layer mutation; only receipt-grade money paths await
-- ProfileService.forceSave (the MonetizationService durability seam).
--
-- LIFECYCLE: house services are require-booted singletons with no stop()
-- (QuestService / DevCommandService / IslandService have none); this module
-- matches — module-local state only, remotes (re-)fetched on init(), and the
-- one init() seam exists only because C-22 wires the remotes after boot
-- (the house binds-at-require pattern cannot nil-guard a not-yet-created
-- remote without it).
--
-- LISTENER SEAM: setDialogueCompleteListener mirrors the IslandService.
-- setDigListener integrator seam (main.server.lua bridges set*Listener to
-- QuestService's server-only notify* API). UNWIRED until C-22: the bridge
-- call fires AFTER this request's own sync→delta pair, so a quest reward's
-- sync-then-delta never precedes the dialogue event that earned it (the
-- ordering covenant main.server.lua documents on every M3/M4 bridge).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local ProfileService = require(script.Parent:WaitForChild("ProfileService"))
local LiveOpsService = require(script.Parent:WaitForChild("LiveOpsService"))
local ProfileData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ProfileData"))

--------------------------------------------------------------------------------
-- The REAL shared contract (src/shared/DialogueData — Claim C-23 part A),
-- imported directly: the types come from the package's own Types module and
-- the validator from its own DialogueValidator module — the house
-- module-import pattern (services read ProfileData.Profile off a required
-- module), so the shapes can never drift from the frozen shared schema by
-- hand-copying.
--------------------------------------------------------------------------------

local DialogueDataFolder = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("DialogueData")
local Types = require(DialogueDataFolder:WaitForChild("Types"))
local DialogueValidator = require(DialogueDataFolder:WaitForChild("DialogueValidator"))
local DialogueData = require(DialogueDataFolder)

--------------------------------------------------------------------------------
-- Tunables (NFR §1 — TUNE AT PLAYTEST)
--------------------------------------------------------------------------------

-- Spec Risk #1 + CUJ 4: the server's single spatial cutoff. The client's
-- 20-stud prompt distance is PC1's lane (the client watchdog owns hysteresis
-- — the server never wobbles, it is one flat 28-stud gate per request).
local DIALOGUE_MAX_DISTANCE = 28

-- NFR §1: max 5 calls/sec/player. A 0.2s minimum interval between SERVED
-- requests implements exactly that ceiling with the house last-served
-- timestamps idiom (ProfileService :1050-1060 / LiveOpsService :886-896).
local DIALOGUE_ACTION_MIN_INTERVAL = 0.2 -- seconds -- TUNE AT PLAYTEST

local REMOTE_FETCH_TIMEOUT = 5 -- bounded waits only: a premature require may never hang boot

--------------------------------------------------------------------------------
-- State (module-locals only — the service is stateless about conversations;
-- the tables here are per-session hygiene, cleared on leave)
--------------------------------------------------------------------------------

local DialogueService = {}

-- House rate-limit idiom: keyed by UserId; a request inside the interval is
-- dropped fail-silently WITHOUT refreshing, only served requests refresh;
-- PlayerRemoving clears the departed entry (ProfileService :961 pattern).
local lastActionServedAt: { [number]: number } = {}

local remoteCache: { [string]: RemoteEvent } = {}
local missingRemoteWarned: { [string]: boolean } = {}

local dialogueConnection: RBXScriptConnection? = nil
local questListener: ((player: Player, questType: string, npcId: string, actionId: string) -> ())? = nil

--------------------------------------------------------------------------------
-- Remotes: bounded fetch + nil-guard (DevCommandService pattern). The M6
-- remotes are created by C-22's staged REMOTE_NAMES rows, so until that lands
-- DialogueAction/DialogueActionResult resolve nil after the timeout and the
-- service stays dormant. Successes cache; misses stay re-fetchable on the
-- next init().
--------------------------------------------------------------------------------

local function getRemote(name: string): RemoteEvent?
	local cached = remoteCache[name]
	if cached ~= nil then
		return cached
	end
	local remotesFolder = ReplicatedStorage:FindFirstChild("Remotes")
	if remotesFolder == nil then
		if not missingRemoteWarned[name] then
			missingRemoteWarned[name] = true
			warn("[DialogueService] Remotes folder missing — remote '" .. name .. "' unavailable (dormant)")
		end
		return nil
	end
	local remote = remotesFolder:WaitForChild(name, REMOTE_FETCH_TIMEOUT)
	if remote == nil then
		if not missingRemoteWarned[name] then
			missingRemoteWarned[name] = true
			warn("[DialogueService] remote '" .. name .. "' not found after " .. REMOTE_FETCH_TIMEOUT .. "s (dormant)")
		end
		return nil
	end
	remoteCache[name] = remote :: RemoteEvent
	return remoteCache[name]
end

-- §5 result shape: (success, npcId, actionId, clientSignal, reason). The
-- spec's "actionId" argument echoes the client's choiceId — the spec's own
-- §4 sequence diagram uses choiceId in both branches, and the CONTRACT §4
-- DialogueActionResult row documents the echo.
local function sendResult(
	player: Player,
	success: boolean,
	npcId: string,
	choiceId: string,
	clientSignal: string?,
	reason: string?
)
	local resultRemote = getRemote("DialogueActionResult")
	if resultRemote == nil then
		return -- dormant: replies fail silent, never throw (PROTOCOL §5.1)
	end
	resultRemote:FireClient(player, success, npcId, choiceId, clientSignal, reason)
end

local function reject(player: Player, npcId: string, choiceId: string, reason: string)
	sendResult(player, false, npcId, choiceId, nil, reason)
end

--------------------------------------------------------------------------------
-- Inventory consume — the EconomyService consumeKeyItem idiom (init.luau
-- :274-291) replicated LOCALLY on purpose: requiring EconomyService for this
-- would make a dialogue reward depend on the purchase service. Reverse loop,
-- whole-stack removal via table.remove, never a count-0 husk (CONTRACT §1
-- array shape). Precondition: the validator's requiredItem check already
-- proved the player holds `count` units — this only ever prunes a proven
-- balance, across stacks (sanitize permits multiple entries per itemId).
--------------------------------------------------------------------------------

local function consumeHeldItem(profile: ProfileData.Profile, itemId: string, count: number)
	local remaining = count
	for index = #profile.treasureInventory, 1, -1 do
		local stack = profile.treasureInventory[index]
		if stack.itemId == itemId then
			if stack.count <= remaining then
				remaining -= stack.count
				table.remove(profile.treasureInventory, index)
			else
				stack.count -= remaining
				remaining = 0
			end
			if remaining == 0 then
				break
			end
		end
	end
end

--------------------------------------------------------------------------------
-- The one C→S handler — SPEC-DIALOGUE-SYSTEM §4's execution flow, in order.
--------------------------------------------------------------------------------

local function onDialogueAction(player: Player, npcId: unknown, choiceId: unknown)
	-- §4 step 1 — RATE LIMIT (NFR §1). Inside the interval: dropped
	-- fail-silently WITHOUT refreshing the timestamp and without reaching any
	-- validator; every request that passes this gate gets a DialogueActionResult
	-- reply (success or typed rejection), so gate-pass == served and the
	-- 0.2s interval caps processed requests at 5/sec/player.
	local lastServedAt = lastActionServedAt[player.UserId]
	if lastServedAt ~= nil and (os.clock() - lastServedAt) < DIALOGUE_ACTION_MIN_INTERVAL then
		return -- inside the per-player cooldown: ignored fail-silently
	end
	lastActionServedAt[player.UserId] = os.clock()

	-- §4 step 2 — ARG VALIDATION. Remote args are client-controlled; both must
	-- be strings (defensive typeof — the only untyped boundary in this file).
	-- The rejection echoes empty strings: never bounce unvalidated client data
	-- back at the client.
	if typeof(npcId) ~= "string" or typeof(choiceId) ~= "string" then
		reject(player, "", "", "InvalidArgs")
		return
	end

	-- §4 step 3 — WRITE HEALTH (spec Risk #3): mutating under a lost session
	-- lease silently loses the write (reclaim adopts the store's copy over the
	-- live tables). The money paths adopted isWriteSuspended in Phase 1 PC2;
	-- dialogue flag/loot writes are the same class of commit.
	if ProfileService.isWriteSuspended(player) then
		reject(player, npcId, choiceId, "SessionBusy")
		return
	end

	-- §4 step 4 — ANCHOR RESOLUTION. Primary: the world's tagged anchor parts
	-- (CollectionService tag "NPCAnchor", attribute NPCId == npcId — the same
	-- repo PascalCase tag convention LiveOpsService's dressing props use).
	-- Fallback: Types.CANONICAL_ANCHORS, the frozen static set (PC1's client
	-- prompt placement shares it). Neither means the npcId names no known NPC.
	local anchorPosition: Vector3? = nil
	for _, taggedInstance in CollectionService:GetTagged("NPCAnchor") do
		if taggedInstance:IsA("BasePart") and taggedInstance:GetAttribute("NPCId") == npcId then
			anchorPosition = taggedInstance.Position
			break
		end
	end
	if anchorPosition == nil then
		local canonical = Types.CANONICAL_ANCHORS[npcId]
		if canonical ~= nil then
			anchorPosition = Vector3.new(canonical.x, canonical.y, canonical.z)
		end
	end
	if anchorPosition == nil then
		reject(player, npcId, choiceId, "UnknownNpc")
		return
	end

	-- Character position for the spatial gate; no character = nothing to bound.
	local character = player.Character
	if character == nil then
		reject(player, npcId, choiceId, "NoCharacter")
		return
	end
	local characterPosition = character:GetPivot().Position

	-- §4 step 5 — PROXIMITY: one flat 28-stud cutoff, server-side, every
	-- request (Risk #1). The client's 20-stud prompt + watchdog hysteresis is
	-- PC1's lane; the server never trusts either.
	if (anchorPosition - characterPosition).Magnitude > DIALOGUE_MAX_DISTANCE then
		reject(player, npcId, choiceId, "OutOfRange")
		return
	end

	-- §4 step 6 — LOOKUP. The service is STATELESS: no conversation cursor, no
	-- per-player node tracking. The (npcId, choiceId) pair resolves the choice
	-- anywhere in the NPC's nodes (small linear scan — node counts are dozens,
	-- and the id is unique per NPC by the §3 aggregator invariant).
	local profile = ProfileService.getProfile(player)
	if profile == nil then
		reject(player, npcId, choiceId, "NoProfile")
		return
	end
	local npc = DialogueData.getNPC(npcId)
	if npc == nil then
		-- An anchor/canonical entry existed but no content: a data desync, not
		-- a client lie — same closed reason either way (no enumeration signal).
		reject(player, npcId, choiceId, "UnknownNpc")
		return
	end
	local choice: Types.DialogueChoice? = nil
	for _, node in npc.nodes do
		for _, candidate in node.choices do
			if candidate.id == choiceId then
				choice = candidate
				break
			end
		end
		if choice ~= nil then
			break
		end
	end
	if choice == nil then
		reject(player, npcId, choiceId, "UnknownChoice")
		return
	end

	-- §4 step 7 — ACTIVE EVENT: the validator's activeEventId condition reads
	-- the same LiveOpsConfig window every other §6.4 consumer sees.
	local activeEventId = LiveOpsService.getActiveEvent().id

	-- §4 step 8 — ATOMIC VALIDATION (the Risk #2 chokepoint): the validator
	-- evaluates the choice's condition AND its action's prerequisites against
	-- the live profile. No mutation above this line, none below it on failure.
	local allowed, failureReason = DialogueValidator.canExecuteChoice(profile, npcId, choice, activeEventId)
	if not allowed then
		-- The validator's reason contract is (false, reason); the fallback is
		-- unreachable defensive typing, not a fourth-source reason string.
		reject(player, npcId, choiceId, failureReason or "ConditionFailed")
		return
	end

	local action = choice.action

	-- §4 step 9 — DELTAS. A choice WITHOUT an action is a legal dialogue step
	-- (pure lore navigation): no flag, no inventory, no currency — just advance.
	if action ~= nil then
		local doubloonsDelta, consumedItem, flagKey = DialogueValidator.applyActionDeltas(profile, npcId, action)
		-- Synchronous in-memory commit (NFR §1: closes the packet-spam window —
		-- a second request inside the cooldown sees the committed flag already
		-- set and the validator refuses the repeat grant).
		if flagKey ~= nil then
			profile.questFlags[flagKey] = true
		end
		if consumedItem ~= nil then
			consumeHeldItem(profile, consumedItem.itemId, consumedItem.count)
		end
		-- Rewards are add-only (DOUBLOON_SOURCES.dialogueReward.kind == "add",
		-- §11.3 rule 2): a spend-shaped dialogue action would need its own
		-- spend source + a fresh validation path, so negative deltas are
		-- ignored, not applied.
		if doubloonsDelta > 0 then
			profile.doubloons += doubloonsDelta
		end

		-- §4 step 10 — SYNC COVENANT (§3.3): ProfileSync FIRST, DoubloonDelta
		-- SECOND, the load-bearing EconomyService.commitSpend order (:320-327).
		-- No mutation without a sync; a pure-navigation choice mutates nothing
		-- and sends nothing here (the client already holds this exact state).
		ProfileService.fireSync(player)
		if doubloonsDelta > 0 then
			local deltaRemote = getRemote("DoubloonDelta")
			if deltaRemote ~= nil then
				-- amount = the NEW total (§11.3 rule 1); source = the frozen
				-- constant, never a raw string (§11.3 rule 4).
				deltaRemote:FireClient(player, profile.doubloons, ProfileData.DOUBLOON_SOURCES.dialogueReward.id)
			end
		end

		-- Quest hook: fired AFTER this request's own sync→delta pair, per the
		-- main.server.lua bridge covenant (a quest reward's sync-then-delta
		-- never precedes the event that earned it). UNWIRED until C-22 —
		-- setDialogueCompleteListener below is the integrator's seam.
		if questListener ~= nil and action.triggerQuestType ~= nil then
			questListener(player, action.triggerQuestType, npcId, action.id)
		end
	end

	-- §4 step 11 — RESULT: success carries the action's clientSignal (nil for
	-- pure navigation); rejections never carry one.
	sendResult(player, true, npcId, choiceId, if action ~= nil then action.clientSignal else nil, nil)
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------

-- Binds (or re-binds) the DialogueAction handler. Nil-guards the missing M6
-- remotes (warn + no connection) so the dormant module can be required and
-- even init()'d before C-22's wiring without hanging or throwing; call again
-- after the remotes exist to re-fetch and bind.
function DialogueService.init()
	local actionRemote = getRemote("DialogueAction")
	if actionRemote == nil then
		warn("[DialogueService] staying DORMANT — DialogueAction remote absent (C-22 wiring not landed)")
		return
	end
	if dialogueConnection ~= nil then
		dialogueConnection:Disconnect()
		dialogueConnection = nil
	end
	dialogueConnection = actionRemote.OnServerEvent:Connect(function(player: Player, npcId: unknown, choiceId: unknown)
		onDialogueAction(player, npcId, choiceId)
	end)
end

-- Integrator seam (main.server.lua bridges it to QuestService's server-only
-- notify* API once C-22 lands — the setDigListener pattern). The listener
-- fires only for choices whose action carries a triggerQuestType, after the
-- sync→delta pair; the receiving hook re-validates everything server-side.
function DialogueService.setDialogueCompleteListener(fn: ((
	player: Player,
	questType: string,
	npcId: string,
	actionId: string
) -> ())?)
	questListener = fn
end

-- House hygiene: clear the departed player's rate entry (ProfileService :961
-- — stale entries were bounded anyway; this keeps the table exact).
Players.PlayerRemoving:Connect(function(player)
	lastActionServedAt[player.UserId] = nil
end)

return DialogueService
