# DialogueService (server) — SPEC-DIALOGUE-SYSTEM §4 authority layer

Claim C-23 part B. `src/server/DialogueService/init.luau` is the sole server
gate for NPC dialogue. The shared contract it validates against is
`src/shared/DialogueData/**` (Claim C-23 part A): `Types`, `DialogueValidator`,
and the `init.luau` aggregator. This service owns **zero** dialogue content.

## Stateless architecture (Alternative A rejected)

The server does **not** track which dialogue node a player is on. A
client-tracked node cursor is spoofable, and a server-tracked one adds
per-player session state for zero security gain (spec §2 "The Problem" + the
§4 note). Every request names `(npcId, choiceId)`; the choice's own
`condition` + `action` carry all the authority, so each request is
re-validated from scratch against the shared contract. Choice ids are unique
per NPC (§3 aggregator invariant), so the stateless linear scan is
unambiguous. Any client that skips nodes, replays a choice, or edits its own
path hits the same validator a legitimate client does.

## Server-side execution order (§4, verbatim, per request)

1. **Rate limit** — `lastActionServedAt[userId]` house idiom; inside the
   `DIALOGUE_ACTION_MIN_INTERVAL = 0.2s` window the request is dropped
   fail-silently, no timestamp refresh, no validator run. Gate-pass == served
   (every gate-passing request gets a result reply), so the ceiling is the
   NFR §1 max of 5 calls/sec/player. `TUNE AT PLAYTEST`.
2. **Arg validation** — `typeof(npcId) ~= "string" or typeof(choiceId) ~=
   "string"` → reject `InvalidArgs` (remote args are client-controlled; the
   rejection echoes empty strings, never unvalidated data).
3. **Write health** — `ProfileService.isWriteSuspended` → `SessionBusy`
   (spec Risk #3: a write under a lost lease is silently discarded by the
   reclaim merge).
4. **Anchor resolution** — `CollectionService:GetTagged("NPCAnchor")` part
   with attribute `NPCId == npcId` (uses `part.Position`); fallback
   `Types.CANONICAL_ANCHORS[npcId]` (frozen static set, shared with PC1's
   client prompt placement); neither → `UnknownNpc`. `player.Character` nil →
   `NoCharacter`.
5. **Proximity** — `(anchor - characterPivot).Magnitude <= 28`
   (`DIALOGUE_MAX_DISTANCE = 28`) else `OutOfRange`. The client's 20-stud
   prompt distance is PC1's lane; hysteresis lives in the client watchdog —
   the server is one flat cutoff (spec Risk #1 + CUJ 4).
6. **Lookup** — `ProfileService.getProfile` (nil → `NoProfile`);
   `DialogueData.getNPC` (nil → `UnknownNpc` — data desync, not a client
   lie, same closed reason); linear scan of `npc.nodes` for the choice id
   (nil → `UnknownChoice`).
7. **Active event** — `LiveOpsService.getActiveEvent().id` (the `EventDef`
   field is `.id`) passed into validation.
8. **Atomic validation — the chokepoint** —
   `DialogueValidator.canExecuteChoice(profile, npcId, choice, activeEventId)`;
   on failure the validator's reason string is the rejection reason. No
   mutation happens before this line; none after it on failure (spec Risk #2,
   the prerequisite-bypass exploit).
9. **Deltas** — `choice.action == nil` is a legal pure-lore step: advance
   only. Otherwise `applyActionDeltas` → `profile.questFlags[flagKey] = true`
   (synchronous commit, NFR §1 — closes the packet-spam window: the repeat
   request inside the cooldown fails the validator on the already-set flag);
   `consumedItem` pruned by the EconomyService `consumeKeyItem` reverse-loop
   idiom, replicated locally (no count-0 husks, CONTRACT §1); `doubloons`
   increased only for `doubloonsDelta > 0` (rewards are add-only —
   `DOUBLOON_SOURCES.dialogueReward.kind == "add"`).
10. **Sync covenant** — `ProfileService.fireSync(player)` strictly before the
    `DoubloonDelta` fire (CONTRACT §3.3; the load-bearing EconomyService
    `commitSpend` order, init.luau :320-327). Delta fires only when
    `doubloonsDelta > 0`, as `(newTotal, DOUBLOON_SOURCES.dialogueReward.id)`
    — new-total semantics (§11.3 rule 1), frozen constant not a raw string
    (§11.3 rule 4).
11. **Result** — success: `(true, npcId, choiceId, action.clientSignal, nil)`;
    any rejection: `(false, npcId, choiceId, nil, reason)`. The spec's
    "actionId" argument echoes the client's `choiceId` (the §4 sequence
    diagram uses choiceId in both branches; CONTRACT §4 row documents it).

## Security model

- **Zero client authority**: the client names an npc/choice; everything else
  (proximity, prerequisites, ownership, event window, rates) is recomputed
  server-side from the profile and the world.
- **Spatial bounding**: tagged world anchors with a frozen canonical
  fallback; flat 28-stud cutoff on every request.
- **Atomic chokepoint**: no mutation precedes `canExecuteChoice` (Risk #2).
- **Rate limit**: 0.2s min interval = 5 processed requests/sec/player; drops
  never refresh and never reach a validator.
- **Synchronous flag commit**: `questFlags[flagKey] = true` in-memory before
  any reply — the cooldown + flag set together close the spam window (NFR §1).
- **Closed reason set**: `SessionBusy`, `UnknownNpc`, `NoCharacter`,
  `OutOfRange`, `NoProfile`, `UnknownChoice`, `InvalidArgs`, plus the
  validator's reason strings (and the unreachable `ConditionFailed` typing
  fallback). No reason distinguishes anchor-absent from data-absent NPCs —
  no enumeration signal.

## Dormant until C-22 + the staged main.server.lua diff

main.server.lua is held by Claim C-22, so nothing requires this module yet
and the `DialogueAction` / `DialogueActionResult` remotes do not exist.
`init()` fetches remotes with a bounded (5s) WaitForChild and nil-guards a
miss (warn + no connection — the DevCommandService pattern), so a premature
require can never hang boot; `init()` is re-fetchable. Lifecycle matches the
house convention: services are require-booted singletons with no `stop()`
(QuestService / DevCommandService / IslandService have none), so none exists
here; `init()` exists only because the remotes arrive after boot. No
`forceSave` call — quest-scale writes ride autosave/release like every other
quest-layer mutation; only receipt-grade money paths force (the deliberate
house choice). The quest hook uses the `set*Listener` seam and is unwired
until C-22 bridges it below.

PC1/PC2 apply exactly these three hunks when C-22 closes:

```luau
-- HUNK 1 — main.server.lua header comment + REMOTE_NAMES.
-- Line 4 currently reads "ALL twenty-two RemoteEvents"; the table ALREADY
-- holds 23 entries (the header and the :436 boot print are stale), so the
-- count comment goes 23 -> 25 with these two additions. Change line 3 to:
--   1. Create ReplicatedStorage.Remotes and ALL twenty-five RemoteEvents at runtime
-- Append to the REMOTE_NAMES table, after the "RollCrate" entry's closing
-- brace and before the table's closing `}`:

	-- M6 dialogue (SPEC-DIALOGUE-SYSTEM §5; validation lives in
	-- DialogueService — rate 5/s per player, write health, proximity ≤ 28,
	-- and the §4 step-8 validator chokepoint before ANY mutation)
	-- C->S
	"DialogueAction", -- (npcId: string, choiceId: string) - choice request; re-validated server-side
	-- S->C
	"DialogueActionResult", -- (success: boolean, npcId: string, actionId: string, clientSignal: string?, reason: string?)

-- HUNK 2 — service require + init, after the "-- 15. DevCommands" block
-- (house numbering; binds the handler or nil-guards dormant):

-- 16. Dialogue: the M6 NPC dialogue authority (SPEC-DIALOGUE-SYSTEM §4) —
--     STATELESS (no node cursor; every request re-validated against the
--     shared DialogueData contract) and DORMANT until the two M6 remotes
--     above exist: init() bounded-fetches them and nil-guards a miss
--     (warn + no connection), so this can never hang boot.
local DialogueService = require(serverFolder:WaitForChild("DialogueService"))
DialogueService.init()

-- HUNK 3 — quest bridge, alongside the M3/M4 set*Listener bridges in the
-- cross-service quest-hook wiring section. Fired by DialogueService only for
-- choices whose action carries triggerQuestType, AFTER its own sync->delta
-- pair (the bridge covenant).
--
-- ⚠️ RECEIVER CAVEAT (C-23 claim record, verified 2026-11-15): QuestService
-- has NO public notify-by-questId seam. notifyTaskCompleted(player, taskId)
-- (QuestService/init.luau:1120) is a task-id seam that acts ONLY on
-- taskId == "petal_box" — piping "dig_any_five" into it would be a SILENT
-- NO-OP. Daily quests progress via typed event hooks (notifyDig, notifySell,
-- …) or the INTERNAL addQuestProgress. Until QuestService grows a public
-- addQuestProgress-style seam (small, separate coordination with the C-22
-- boot wiring), the bridge body is a no-op placeholder — triggerQuestType
-- actions still complete (flag + doubloons + sync all apply); only the
-- quest-progression side effect is dormant.
DialogueService.setDialogueCompleteListener(function(player: Player, questType: string, npcId: string, actionId: string)
	-- DEFERRED: no public QuestService receiver exists yet (see caveat above).
	-- Candidate: a QuestService.addQuestProgressByQuestId public seam.
end)
```

Also fix the stale boot print at main.server.lua:436 — `"22 remotes created"`
→ `"25 remotes created"` (the print said 22 while the table already held 23).

## Open items for the orchestrator

- The quest bridge is intentionally a no-op placeholder (receiver caveat in
  HUNK 3): landing quest progression from dialogue rewards needs a small
  public QuestService seam — coordinate before wiring it, do not reuse
  notifyTaskCompleted.
- The dialogue types no longer need a lint deferral: this file now imports
  the shared modules directly (`Types` / `DialogueValidator` / `DialogueData`
  from ReplicatedStorage.Shared.DialogueData) — no local type mirrors, no
  module cast, nothing left to drift from the frozen shared schema.
