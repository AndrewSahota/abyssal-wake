# DialogueData — tree-authoring guide (claim C-23, SPEC-DIALOGUE-SYSTEM §2/§3/§6/§7/§8)

Pure shared data for the headless NPC dialogue layer. No services, no
instances, no remotes here: `DialogueService` (server lane) consumes this
module verbatim and re-validates everything before any mutation; the client
renderer is PC1's lane and reads the same tables.

## File map

| File | Contents |
|---|---|
| `Types.luau` | §2 schema types + `CANONICAL_ANCHORS` (static fallback positions, §7) |
| `DialogueValidator.luau` | §3 pure predicates/deltas (`isConditionMet`, `canExecuteAction`, `canExecuteChoice`, `applyActionDeltas`) |
| `init.luau` | Facade: `getNPC` / `getAllNPCs` / `getIslandNPCs` + `Types` / `Validator` re-exports |
| `Catalogs/Harbor.luau` … `Catalogs/Burnt.luau` | One `NPCProfile` per NPC, 8 total (§7/§8 roster) |

## Schema summary

| Type | Fields |
|---|---|
| `DialogueCondition` | `requiredFlags`, `forbiddenFlags`, `minDoubloons`, `requiredItem {itemId,count}`, `requiredChart`, `minBoatTier`, `activeEventId` — all optional |
| `DialogueReward` | `id`, `doubloons?`, `consumedItem {itemId,count}?`, `grantFlag?`, `triggerQuestType?`, `clientSignal?` |
| `DialogueChoice` | `id`, `label` (≤ 40 chars), `nextNodeId?` (nil = terminal), `condition?`, `action?` |
| `DialogueNode` | `id`, `speakerName`, `speakerTitle?`, `text`, `eventOverride? {eventId,text}`, `choices` (≥ 1 on non-terminal nodes) |
| `NPCProfile` | `npcId`, `displayName`, `islandId`, `worldAnchor {x,y,z}`, `rootNodeId`, `nodes`, `actions?` |

## Condition semantics (evaluation order is fixed, first failure wins)

1. `requiredFlags` — every flag present in `profile.questFlags` (`missing_flag`)
2. `forbiddenFlags` — none present (`forbidden_flag`) — how a completed one-shot option is hidden
3. `minDoubloons` — `profile.doubloons >= n` (`insufficient_doubloons`)
4. `requiredItem` — held count across ALL `treasureInventory` stacks >= count (`missing_item`)
5. `requiredChart` — `profile.mapsOwned[chart] == true` (`missing_chart`)
6. `minBoatTier` — `profile.upgrades.boatTier >= n` (`boat_tier`)
7. `activeEventId` — must equal the LiveOps event id the service passes in (`event_mismatch`)

## Reward semantics + the `dlg:done:` namespace

Every `DialogueReward` gets a completion flag — the idempotency commit key:
`action.grantFlag` if set, otherwise the derived default
`dlg:done:<npcId>:<actionId>` (spec §6 namespace, written into
`profile.questFlags` as `true`; string-keyed set, zero schema impact). A
repeat fails `already_done` BEFORE any affordability check — that is CUJ 3
(re-open hides/replaces the consumed option). `consumedItem` costs are
checked against the held count across stacks; the SERVER removes items and
prunes emptied stacks (array-shape rule, CONTRACT §1) — the pure validator
only reports the delta. `clientSignal` (e.g. `"openShop:boatStand"`,
`"revealWaypoint:SmugglersAtoll"`) is echoed back on success;
`triggerQuestType` must be a REAL `DAILY_QUEST_CATALOG` id — never an
invented one.

## TUNE policy for doubloons

Every reward amount is TUNE-flagged and stays inside the 25–150 band.
Grants fire as `DoubloonDelta(newTotal, "dialogueReward")` — the source is
registered once in `ProfileData.DOUBLOON_SOURCES` (§11.3 rule 4); the
ProfileSync-precedes-DoubloonDelta covenant (CONTRACT §3.3) holds on every
path.

## Event gating

`eventOverride = { eventId = "goldenCurrent", text = ... }` swaps a node's
text while the event runs; `condition.activeEventId = "goldenCurrent"` gates
a whole choice. Only REAL `LiveOpsConfig` event ids
(`doubloonFestival`, `krakenSeason`, `petalRegatta`, `pirateArmada`,
`goldenCurrent`, `fleetSurge`) are ever used.

## Validation contract (what `src/tests/Dialogue.spec.luau` enforces)

- Catalog integrity: exactly the 8 canonical npcIds; roots resolve; every
  `nextNodeId` resolves or is nil-by-design; no unreachable nodes; no
  duplicate choice ids per NPC; non-terminal nodes have >= 1 choice;
  islandIds are the 8 real IslandService ids; anchors match
  `CANONICAL_ANCHORS`; labels and texts non-empty.
- Validator semantics: every condition field met/unmet (incl. split-stack
  item counting and the `minBoatTier` boundary), flag derivation +
  `grantFlag` override, `already_done`, `insufficient_item`, the atomic
  `canExecuteChoice` combine, `applyActionDeltas` purity.
- Replay prevention: CUJ 2 end-to-end purely — first pass passes, applying
  the deltas makes the second pass fail `already_done`.
- `DOUBLOON_SOURCES`: the `dialogueReward` entry (kind `"add"`, owner
  `"DialogueService"`).

## How DialogueService consumes it

`getNPC(npcId)` → resolve the anchor (CollectionService tag `NPCAnchor` +
`NPCId` attribute is authoritative; `CANONICAL_ANCHORS` is the static
fallback) → on `DialogueAction(npcId, choiceId)` re-validate proximity
(≤ 28 studs), write health, rate (5/s per player), then
`Validator.canExecuteChoice` before applying `applyActionDeltas` and writing
`questFlags[flagKey] = true`; reply on `DialogueActionResult` (reason set
only on failure).
