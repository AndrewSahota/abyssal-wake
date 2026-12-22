--!strict
-- Branding — the single source of the game's user-facing identity
-- (SPEC-M4-M5-LiveOps §15). The final game name is an open decision
-- (§18 Q6: the availability/trademark check is an M5 deliverable checklist
-- item, and its outcome is a user decision, not a spec decision), so:
--   1. NO spec, config, or code file may hardcode a game name (§15.1) — the
--      displayName below is the ONE place the name exists. Renaming happens
--      HERE and nowhere else.
--   2. Every user-visible string renders from frozen config data — game-level
--      identity from this table, and per-item display strings from the frozen
--      Shared catalogs (ProductCatalog product names, LiveOpsConfig event
--      names, ProfileData treasure display names) (§15.3: all UI text renders
--      from config — no literal names in controllers/services; PROTOCOL §5.2
--      module hygiene applies to strings too).
--
-- Frozen Shared pure data, dependency-free like ProfileData: no services, no
-- instances, no requires (CONTRACT §3.2 convention).

local Branding = {}

--------------------------------------------------------------------------------
-- Types
--------------------------------------------------------------------------------

export type BrandingConfig = {
	displayName: string, -- the title every UI surface renders (§15.1/§15.3)
}

--------------------------------------------------------------------------------
-- CONFIG — displayName verbatim from §15.1, pending §18 Q6's trademark
-- check (§15.2). No urgency or scarcity language may ever ship in any
-- product string (§9.4) — this config and the catalog display names are the
-- only string sources a surface may render.
--------------------------------------------------------------------------------

local BRANDING_CONFIG: BrandingConfig = {
	displayName = "Kraken Seas (working title)", -- §15.1 verbatim; pending §18 Q6
}
Branding.CONFIG = BRANDING_CONFIG

--------------------------------------------------------------------------------
-- Freezing — read-only from every consumer (same shallow-freeze policy as
-- ProfileData/LiveOpsConfig).
--------------------------------------------------------------------------------

table.freeze(Branding.CONFIG)
table.freeze(Branding)

return Branding
