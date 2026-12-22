# CrewQuestService

## Overview
Server manager for cooperative multiplayer squad quests, coordinating shared harbor board rolls, crew acceptance validation, multi-player objective progression, and synchronized crew reward payouts.

## Interface
- `CrewQuestService.notifyDig(player: Player, islandId: unknown, successful: unknown): ()` — Receives excavation progress notifications from IslandService.
- `CrewQuestService.notifyAmbushWon(player: Player): ()` — Receives pirate combat victory notifications from CombatService.
- `CrewQuestService.notifyTaskCompleted(player: Player, taskId: unknown): ()` — Receives task completion notifications.
- `CrewQuestService.notifyIslandTaskCompleted(player: Player, islandId: unknown): ()` — Receives island-specific completion notifications.
- `CrewQuestService.getSquadQuestForDay(day: number): (string?, SquadQuestDef?)` — Calculates the deterministic squad quest definition for a UTC day number.
- `CrewQuestService.getActiveQuestForPlayer(player: Player): SquadQuestState?` — Returns current squad quest progress for a player's boat.

## Invariants
- Client/Server: Server authoritative validation on all remote events.
- `AcceptSquadQuest` validation rules:
  - Requesting player root part must be within 15 studs of a tagged `QuestBoard`.
  - Selected questId must match today's deterministic daily squad roll.
  - Minimum 2 real human players must be verified aboard the vessel (seated or on deck within bounding box + 10 studs).
  - Vessel must not have an active or already completed squad quest for the day.
  - Any validation discrepancy rejects silently with zero state modifications.
- Ephemeral lifecycle: squad quest state is session-scoped in server memory; server termination abandons in-flight squad quests without partial data persistence.
- Shared rewards: doubloon and item cache rewards are credited atomically to all verified crew members aboard upon completion.

## Side Effects
- Listens to `AcceptSquadQuest` RemoteEvent; replicates updates via `SquadQuestState` RemoteEvent.
- Awards doubloons and items via `ProfileService` to all qualifying crew members.
- Pushes `SquadQuestAccepted` and `SquadQuestCompleted` telemetry events.

## Verification
- Run: `lune run src/tests/run.luau`
