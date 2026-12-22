# AnalyticsService

## Overview
Server-side telemetry transport that periodically drains the shared in-memory telemetry queue, filters and sanitizes event payloads according to strict privacy rules, and forwards custom and economy events to Roblox AnalyticsService.

## Interface
- `AnalyticsService.drainNow(reason: string): ()` — Forces an immediate drain and dispatch of queued telemetry envelopes with a diagnostic reason tag.
- `AnalyticsService.getCounters(): { [string]: number }` — Returns diagnostic telemetry ingestion counters (`forwarded`, `rejectedPii`, `unknownEvent`, `unresolvable`, `strippedFields`, `failed`) as a snapshot copy.

## Invariants
- Zero client accessibility: purely server-resident transport with no client remote exposure.
- Strict privacy gate: any envelope carrying forbidden identifier keys (`name`, `displayName`, `text`, `message`, `chat`, or `*Text`/`*Name` suffixes) is rejected in its entirety without logging payload content.
- Closed event whitelist: only event types formally defined in `Shared/Telemetry.EVENTS` are forwarded.
- Resilience: all dispatches to Roblox AnalyticsService are wrapped in `pcall`; failures in Studio or network outages degrade silently without interrupting gameplay loops.
- Bounded shutdown: flush routines on `game:BindToClose` and `Players.PlayerRemoving` execute non-yielding dispatches within the 25-second shutdown budget.

## Side Effects
- Invokes Roblox `AnalyticsService:LogCustomEvent` and `AnalyticsService:LogEconomyEvent`.
- Drains and clears queued envelopes from `Shared/Telemetry`.
- Writes diagnostic logs upon server actor events or catastrophic telemetry failures.

## Verification
- Run: `lune run src/tests/run.luau`
