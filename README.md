# Kraken Seas

> **Status: Archived / Experimental** — This repository is preserved as a public archive and is no longer actively developed.

Kraken Seas is a cooperative multiplayer naval adventure and combat game written in Luau for Roblox. Players crew ships across an 8-island voxel-SDF archipelago, take on quests and encounters, trade and upgrade gear, and fight the Kraken together.

## What's Inside

- **8-island voxel-SDF archipelago** (`src/server/IslandService/`): Procedural archipelago layout, island kits, and NPC builders.
- **Custom boat physics & shipbuilding** (`src/server/BoatService/`): Hull building and server-authoritative vessel handling.
- **Cooperative gameplay systems** (`src/server/`): Crew management, crew quests, dialogue, economy, museum, trading, analytics, live ops, combat, and Kraken encounters.
- **Client controllers & UI** (`src/client/`): Atmosphere, camera, combat, compass, crew HUD, dialogue, shop views, VFX, and a shared `UiKit`.
- **Shared modules & tests** (`src/shared/`, `src/tests/`): Shared game logic and headless Lune/TestEZ unit test suites (310+ tests).
- **Tooling & scripts** (`tools/`, `scripts/`): `LedgerSim.luau` simulation tool and `build_assets_bundle.luau` asset bundler.

## Toolchain

Pinned via [Aftman](https://github.com/LPGhatguy/aftman) in [`aftman.toml`](aftman.toml):

- **Rojo** `7.5.1` — project sync and place builds (`default.project.json`)
- **Lune** `0.11.1` — headless Luau runtime for CI and unit tests
- **Selene** `0.28.0` — Luau linting (`selene.toml`, `roblox.yml`)
- **StyLua** `2.1.0` — Luau formatting (`.stylua.toml`)
- **Wally** `0.3.2` — package management (`wally.toml`)

CI runs in [`.github/workflows/ci.yml`](.github/workflows/ci.yml).

## Getting Started

```bash
# Install pinned CLI tools
aftman install

# Build the place file with Rojo
rojo build -o kraken-seas.rbxlx

# Lint and check formatting
selene src
stylua --check src
```

## Notes

This archive contains only the game source code, assets, build/simulation scripts, toolchain configuration, and CI workflow. Internal design documents, local agent configs, and generated place files (`.rbxlx`) are excluded.
