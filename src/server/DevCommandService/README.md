# DevCommandService

## Overview
Server-authoritative developer control system handling administrative and playtest commands (instant kraken rolls, pirate ambushes, vessel speed adjustments, and coordinate teleportation) across chat and dev GUI remote events.

## Interface
- `DevCommandService.execute(player: Player, rawCommand: string, rawArg: any?): boolean` — Central execution chokepoint parsing and running developer commands. Supported commands:
  - `kraken` — Forces immediate kraken event targeting the player's boat.
  - `pirate` / `skiff` — Forces immediate pirate skiff ambush.
  - `speed <studs/s>` — Adjusts boat forward propulsion velocity override.
  - `tp <destination>` — Teleports boat/player to named islands (`harbor`, `cherry`, `whisper`, `smuggler`, `desert`, `jungle`, `pirate`, `burnt`, `kraken`).
  - `help` — Emits list of supported commands.

## Invariants
- Client/Server: Server authoritative validation on all remote events.
- Authorization gate: Commands execute only if `RunService:IsStudio() == true`, `player.UserId == game.CreatorId`, or `player.UserId == ADMIN_USER_ID` (pinned UserId `971637216`).
- Silent rejection: Invocations by unauthorized players fail silently with zero state modifications and zero feedback to obscure command existence.
- Unified routing: Invocations via RemoteEvent, `Player.Chatted`, or `TextChatService` channel through the single `execute` method.

## Side Effects
- Connects to `DevCommand` RemoteEvent; sends feedback to client via RemoteEvent and `TextChatService` system channels.
- Triggers spatial teleports and speed overrides via `BoatService`.
- Initiates combat and encounter sequences via `CombatService` and `KrakenService`.

## Verification
- Run: `lune run src/tests/run.luau`
