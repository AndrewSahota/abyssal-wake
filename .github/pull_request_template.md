## Summary & Claim Reference

* **Claim ID**: `C-XX` (must match an active claim in `00-Docs/COORDINATION.md`)
* **Specification**: `00-Docs/SPECS/SPEC-...`
* **Lead PC**: `PC1` / `PC2`

---

## Changes Introduced

- Description of changes...

---

## 4-Gate Quality Verification (Mandatory)

All four gates must pass with 0 errors before merging:
- [ ] **Gate 1 (Selene Linter)**: `selene src` (0 errors, 0 warnings)
- [ ] **Gate 2 (StyLua Formatter)**: `stylua --check src` (clean format pass)
- [ ] **Gate 3 (Lune Unit Tests)**: `lune run src/tests/run.luau` (0 test failures)
- [ ] **Gate 4 (Rojo Build)**: `rojo build default.project.json --output kraken-seas.rbxlx`

---

## Multi-PC & Enclave Protocol Checklist

- [ ] **Single-Writer Enclaves**: Changes to `ProfileData`, `CONTRACT.md`, or `main.server.lua` strictly follow coordination sequencing.
- [ ] **No Client-Authoritative State**: All transactions, currency awards, and inventory mutations are verified server-side.
- [ ] **Zero Unbounded WaitForChild**: In Edit/static mode, no unbounded waits on runtime-generated remotes.
- [ ] **Place Build Compiled**: `kraken-seas.rbxlx` recompiled if any scripts or models changed.
- [ ] **Rule 10 Post-Mortem Logged**: If this PR fixes a bug, runtime glitch, test regression, or platform quirk, a corresponding `ERR-XXX` entry is added to `00-Docs/ERRORS.md` and an automated regression test exists.
