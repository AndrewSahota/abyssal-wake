# Abyssal Wake (Kraken Seas)

> **Archived / Experimental:** I'm no longer actively working on this project and am sharing it as a public code archive. I've moved on to building a new game from scratch with a cleaner architecture.

A cooperative multiplayer naval adventure and combat game written in Luau for Roblox. Players crew ships together across an 8-island voxel-SDF archipelago, take on quests and pirate encounters, upgrade gear, and fight a multi-phase Kraken boss.

## What was fun / interesting to build

Most Roblox projects live entirely inside Roblox Studio with no version control or tests. For this project, I wanted to see how far a real external engineering workflow could go on Roblox:

- **8-island voxel-SDF archipelago** (`src/server/IslandService/`): procedural island layouts, kits, and NPC builders.
- **Server-authoritative boat physics** (`src/server/BoatService/`): custom buoyancy, steering, and hull building.
- **Multiplayer gameplay loops** (`src/server/`): crew management, quests, dialogue, trading, combat, Schema v3 profile migrations, and Kraken boss encounters.
- **Headless CI without Roblox Studio**: a Lune + TestEZ test harness running **310+ unit tests** in GitHub Actions (`.github/workflows/ci.yml`), alongside Rojo, Selene linting, and StyLua formatting.

## Toolchain & quick start

CLI tools are pinned in [`aftman.toml`](aftman.toml) (Rojo, Lune, Selene, StyLua, Wally):

```bash
# Install pinned tools
aftman install

# Build the Roblox place file
rojo build -o kraken-seas.rbxlx

# Run linter and formatter checks
selene src
stylua --check src
```

## Archive note

This public snapshot includes the game source (`src/`), assets, build/simulation scripts (`tools/`, `scripts/`), toolchain configs, and CI workflow. Internal scratch notes and generated `.rbxlx` binaries are omitted.
