# QuestService

## Overview
Server director for the daily quest loop, managing deterministic daily 3-quest board generation, server-authoritative objective tracking, automatic reward disbursement, streak progression with grace/repair windows, and daily free treasure map charts.

## Interface
- `QuestService.notifyDig(player: Player, islandId: unknown, siteId: unknown, successful: unknown): ()` — Ingests dig completion events from IslandService.
- `QuestService.notifyIslandDigSet(player: Player, islandId: unknown): ()` — Ingests multi-island dig progression.
- `QuestService.notifySold(player: Player, amount: unknown): ()` — Ingests doubloon trade revenue events from TradeService.
- `QuestService.notifySailed(player: Player, studs: unknown): ()` — Ingests nautical voyage odometer events from BoatService.
- `QuestService.notifyAmbushWon(player: Player): ()` — Ingests combat victory events from CombatService.
- `QuestService.notifyDonated(player: Player, itemId: unknown): ()` — Ingests artifact donation events from MuseumService.
- `QuestService.notifyGather(player: Player, itemId: unknown): ()` — Ingests resource harvesting events.
- `QuestService.notifyBeaconInstalled(player: Player): ()` — Ingests beacon lens placement events from BurntIsland.
- `QuestService.notifyTaskCompleted(player: Player, taskId: unknown): ()` — Ingests general island task events.
- `QuestService.getBoardQuestIds(player: Player): { string }?` — Resolves the 3 active daily quest catalog IDs for a player.
- `QuestService.getSquadBoardSlot(): (string?, any)` — Bridges the 4th board slot representing today's squad quest.

## Invariants
- Client/Server: Server authoritative validation on all remote events.
- Zero Client Authority: Objective progress is fed strictly via server-side `notify*` callbacks; clients never declare progress, and rewards auto-grant upon completion without manual claim remotes.
- Daily Board Roll: Generates 3 deterministic quests on the first profile interaction of each UTC calendar day.
- Forgiving Streaks: Daily logins increment streak; consecutive absences trigger grace tokens or open a streak repair offer window.
- `RepairStreak` Validation: Caller root part must be <= 15 studs from a tagged `QuestBoard` stand; violations fail silently.
- Free Marked Chart: Generates one daily free map pointing to a canonical island, invoking `IslandService.spawnMarkedSite` with a guaranteed loot table roll.

## Side Effects
- Connects to `RepairStreak` RemoteEvent.
- Fires `ProfileSync` and `DoubloonDelta` RemoteEvents upon reward completion.
- Calls `IslandService.spawnMarkedSite` to instantiate daily marked dig pads.
- Updates player quest progress, streak counters, and reward balances in `ProfileService`.
- Emits `QuestCompleted`, `DailyQuestsGenerated`, `StreakRepaired`, and `Day2Return` telemetry events.

## Verification
- Run: `lune run src/tests/run.luau`
