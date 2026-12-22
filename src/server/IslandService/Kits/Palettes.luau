--!strict
-- Palettes.luau
-- FROZEN (2026-11-15): stable foundation per SPEC-ARCHIPELAGO-MODERNIZATION.md Phase 2.5 — do not modify without orchestrator approval.
-- Official 8 BrickColor palettes for Kraken Seas archipelago biomes.
-- Source: KRAKEN-SEAS-MAP-ARCHITECTURE-PLAN.md §3.2 (The "Fisch" Aesthetic Specification)

export type BiomeId =
	| "HarborBay"
	| "CherryLagoon"
	| "WhisperingCove"
	| "SmugglersAtoll"
	| "DesertShoals"
	| "JungleRuins"
	| "PirateFort"
	| "BurntIsland"

export type Palette = {
	Ground: Color3,
	PathRockTrim: Color3,
	StructuresWood: Color3,
	Foliage: Color3,
	InteractableAccent: Color3,
	NeonElement: Color3,
}

export type BrickColorPalette = {
	Ground: BrickColor,
	PathRockTrim: BrickColor,
	StructuresWood: BrickColor,
	Foliage: BrickColor,
	InteractableAccent: BrickColor,
	NeonElement: BrickColor,
}

local HarborBay: Palette = table.freeze({
	Ground = Color3.fromHex("#5B9A4C"), -- Shamrock
	PathRockTrim = Color3.fromHex("#F0D5A0"), -- Light brick yellow
	StructuresWood = Color3.fromHex("#694028"), -- Reddish brown
	Foliage = Color3.fromHex("#348E40"), -- Sea green
	InteractableAccent = Color3.fromHex("#0D69AC"), -- Bright blue
	NeonElement = Color3.fromHex("#00FFFF"), -- Toothpaste
})

local CherryLagoon: Palette = table.freeze({
	Ground = Color3.fromHex("#B1E5A6"), -- Mint
	PathRockTrim = Color3.fromHex("#A3A2A5"), -- Medium stone grey
	StructuresWood = Color3.fromHex("#AE7A59"), -- Dark nougat
	Foliage = Color3.fromHex("#FFB7C5"), -- Blossom Pink
	InteractableAccent = Color3.fromHex("#F5CD30"), -- Bright yellow
	NeonElement = Color3.fromHex("#B1A7FF"), -- Pastel violet
})

local WhisperingCove: Palette = table.freeze({
	Ground = Color3.fromHex("#12EED4"), -- Teal
	PathRockTrim = Color3.fromHex("#635F62"), -- Dark stone grey
	StructuresWood = Color3.fromHex("#AF9483"), -- Linen
	Foliage = Color3.fromHex("#7F8E64"), -- Grime
	InteractableAccent = Color3.fromHex("#0989CF"), -- Electric blue
	NeonElement = Color3.fromHex("#00FFFF"), -- Toothpaste
})

local SmugglersAtoll: Palette = table.freeze({
	Ground = Color3.fromHex("#958A73"), -- Sand yellow
	PathRockTrim = Color3.fromHex("#CC8E69"), -- Nougat
	StructuresWood = Color3.fromHex("#562424"), -- Cocoa
	Foliage = Color3.fromHex("#27462D"), -- Earth green
	InteractableAccent = Color3.fromHex("#DA8541"), -- Bright orange
	NeonElement = Color3.fromHex("#FFB000"), -- Deep orange
})

local DesertShoals: Palette = table.freeze({
	Ground = Color3.fromHex("#D7C59A"), -- Brick yellow
	PathRockTrim = Color3.fromHex("#958A73"), -- Sand yellow
	StructuresWood = Color3.fromHex("#AF9483"), -- Bleached Linen
	Foliage = Color3.fromHex("#5B9A4C"), -- Cactus green
	InteractableAccent = Color3.fromHex("#DA8541"), -- Bright orange
	NeonElement = Color3.fromHex("#FFB000"), -- Deep orange
})

local JungleRuins: Palette = table.freeze({
	Ground = Color3.fromHex("#27462D"), -- Earth green
	PathRockTrim = Color3.fromHex("#A3A2A5"), -- Medium stone grey
	StructuresWood = Color3.fromHex("#6A3909"), -- Burnt Sienna
	Foliage = Color3.fromHex("#5B9A4C"), -- Shamrock
	InteractableAccent = Color3.fromHex("#F5CD30"), -- Bright yellow
	NeonElement = Color3.fromHex("#00FF00"), -- Lime green
})

local PirateFort: Palette = table.freeze({
	Ground = Color3.fromHex("#111111"), -- Really black
	PathRockTrim = Color3.fromHex("#635F62"), -- Dark stone grey
	StructuresWood = Color3.fromHex("#694028"), -- Reddish brown
	Foliage = Color3.fromHex("#562424"), -- Cocoa dead wood
	InteractableAccent = Color3.fromHex("#970000"), -- Crimson
	NeonElement = Color3.fromHex("#FF0000"), -- Really red
})

local BurntIsland: Palette = table.freeze({
	Ground = Color3.fromHex("#383434"), -- Basalt
	PathRockTrim = Color3.fromHex("#635F62"), -- Ash grey
	StructuresWood = Color3.fromHex("#111111"), -- Charcoal
	Foliage = Color3.fromHex("#222222"), -- Charred wood
	InteractableAccent = Color3.fromHex("#FF5500"), -- Molten orange
	NeonElement = Color3.fromHex("#D5733D"), -- Neon orange
})

local Palettes = {
	HarborBay = HarborBay,
	CherryLagoon = CherryLagoon,
	WhisperingCove = WhisperingCove,
	SmugglersAtoll = SmugglersAtoll,
	DesertShoals = DesertShoals,
	JungleRuins = JungleRuins,
	PirateFort = PirateFort,
	BurntIsland = BurntIsland,

	-- Spaced aliases matching architectural plan naming
	["Harbor Bay"] = HarborBay,
	["Cherry Lagoon"] = CherryLagoon,
	["Whispering Cove"] = WhisperingCove,
	["Smuggler's Atoll"] = SmugglersAtoll,
	["Smugglers Atoll"] = SmugglersAtoll,
	["Desert Shoals"] = DesertShoals,
	["Jungle Ruins"] = JungleRuins,
	["Pirate Fort"] = PirateFort,
	["Burnt Island"] = BurntIsland,
}

--- Resolves a BiomeId or display string to a Palette, defaulting to HarborBay if not found.
function Palettes.get(biomeId: string): Palette
	local found = Palettes[biomeId]
	if found then
		return found
	end

	-- Normalized lookup (remove spaces, symbols, lowercase)
	local normalized = string.lower(string.gsub(biomeId, "[%s_'-]", ""))
	for key, palette in Palettes do
		if typeof(palette) == "table" and typeof(key) == "string" then
			if string.lower(string.gsub(key, "[%s_'-]", "")) == normalized then
				return palette
			end
		end
	end

	return HarborBay
end

--- Converts a Color3 Palette into a BrickColorPalette for BrickColor-based constructors.
function Palettes.toBrickColors(palette: Palette): BrickColorPalette
	return {
		Ground = BrickColor.new(palette.Ground),
		PathRockTrim = BrickColor.new(palette.PathRockTrim),
		StructuresWood = BrickColor.new(palette.StructuresWood),
		Foliage = BrickColor.new(palette.Foliage),
		InteractableAccent = BrickColor.new(palette.InteractableAccent),
		NeonElement = BrickColor.new(palette.NeonElement),
	}
end

return table.freeze(Palettes)
