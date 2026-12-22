# Branding

## Overview
Pure-data configuration module serving as the single source of truth for user-facing game identity and title rendering across all client and server UI surfaces (SPEC-M4-M5-LiveOps §15). Prevents game title hardcoding across specs, configs, and codebase, ensuring naming updates occur in a single location.

## Interface
- `Branding.CONFIG: BrandingConfig`: Frozen configuration table exposing `displayName` ("Kraken Seas (working title)").
- `type BrandingConfig = { displayName: string }`: Type definition for branding configuration.

## Invariants
- Single Source of Truth: No spec, config, or script file may hardcode the game title; all UI title text must render dynamically from `Branding.CONFIG.displayName` (§15.1, §15.3).
- Ethical Language Law: No urgency, scarcity, or manipulative marketing language may ship in any branding configuration or product string (§9.4).
- Read-Only Immutability: `Branding` and `Branding.CONFIG` tables are frozen with `table.freeze`, remaining strictly read-only for all consumers.
- Pure Data: Zero external dependencies, Roblox services, Instance references, or `require` calls.

## Side Effects
- None (pure frozen table).

## Verification
- Run: `lune run src/tests/run.luau`
