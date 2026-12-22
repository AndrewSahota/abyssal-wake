--!strict
-- AtmosphereController
-- Client-side controller that smoothly blends Lighting and Atmosphere properties
-- between the 8 island biomes and the open sea (§3.2, §3.4 of KRAKEN-SEAS-MAP-ARCHITECTURE-PLAN.md).

export type LightingSettings = {
	Brightness: number,
	ClockTime: number,
	Ambient: Color3,
	OutdoorAmbient: Color3,
	ColorShift_Top: Color3,
	ColorShift_Bottom: Color3,
	EnvironmentDiffuseScale: number,
	EnvironmentSpecularScale: number,
	ShadowSoftness: number,
}

export type AtmosphereSettings = {
	Density: number,
	Offset: number,
	Color: Color3,
	Decay: Color3,
	Haze: number,
	Glare: number,
}

export type ColorCorrectionSettings = {
	Brightness: number,
	Contrast: number,
	Saturation: number,
	TintColor: Color3,
}

export type BloomSettings = {
	Intensity: number,
	Size: number,
	Threshold: number,
}

export type SunRaysSettings = {
	Intensity: number,
	Spread: number,
}

export type BiomePreset = {
	-- Flattened Lighting properties for direct access
	Brightness: number,
	ClockTime: number,
	Ambient: Color3,
	OutdoorAmbient: Color3,
	ColorShift_Top: Color3,
	ColorShift_Bottom: Color3,
	EnvironmentDiffuseScale: number,
	EnvironmentSpecularScale: number,
	ShadowSoftness: number,

	-- Category tables
	Lighting: LightingSettings,
	Atmosphere: AtmosphereSettings,
	ColorCorrection: ColorCorrectionSettings,
	Bloom: BloomSettings,
	SunRays: SunRaysSettings,
}

export type IslandZone = {
	name: string,
	center: Vector3,
	coreRadius: number,
	transitionRadius: number,
	teleportPosition: Vector3,
	preset: BiomePreset,
}

local function createPreset(
	lighting: LightingSettings,
	atmosphere: AtmosphereSettings,
	colorCorrection: ColorCorrectionSettings,
	bloom: BloomSettings,
	sunRays: SunRaysSettings
): BiomePreset
	return {
		Brightness = lighting.Brightness,
		ClockTime = lighting.ClockTime,
		Ambient = lighting.Ambient,
		OutdoorAmbient = lighting.OutdoorAmbient,
		ColorShift_Top = lighting.ColorShift_Top,
		ColorShift_Bottom = lighting.ColorShift_Bottom,
		EnvironmentDiffuseScale = lighting.EnvironmentDiffuseScale,
		EnvironmentSpecularScale = lighting.EnvironmentSpecularScale,
		ShadowSoftness = lighting.ShadowSoftness,

		Lighting = lighting,
		Atmosphere = atmosphere,
		ColorCorrection = colorCorrection,
		Bloom = bloom,
		SunRays = sunRays,
	}
end

--------------------------------------------------------------------------------
-- Biome Presets (§3.2 & §3.4 of KRAKEN-SEAS-MAP-ARCHITECTURE-PLAN.md)
--------------------------------------------------------------------------------

-- Global Sunny Maritime Baseline (§3.2)
local OPEN_SEA_PRESET: BiomePreset = createPreset({
	Brightness = 2.65,
	ClockTime = 13.5,
	Ambient = Color3.fromRGB(140, 145, 155),
	OutdoorAmbient = Color3.fromRGB(160, 165, 175),
	ColorShift_Top = Color3.fromRGB(255, 245, 225),
	ColorShift_Bottom = Color3.fromRGB(0, 0, 0),
	EnvironmentDiffuseScale = 1.0,
	EnvironmentSpecularScale = 0.25,
	ShadowSoftness = 0.25,
}, {
	Density = 0.22,
	Offset = 0.15,
	Color = Color3.fromRGB(175, 220, 255),
	Decay = Color3.fromRGB(120, 150, 180),
	Haze = 0.5,
	Glare = 0.1,
}, {
	Brightness = 0.02,
	Contrast = 0.12,
	Saturation = 0.28,
	TintColor = Color3.fromRGB(255, 253, 245),
}, {
	Intensity = 0.65,
	Size = 22,
	Threshold = 1.8,
}, {
	Intensity = 0.06,
	Spread = 0.55,
})

-- Harbor Bay: Cozy coastal hub (Moosewood vibe)
local HARBOR_BAY_PRESET: BiomePreset = createPreset({
	Brightness = 2.65,
	ClockTime = 13.5,
	Ambient = Color3.fromRGB(140, 145, 155),
	OutdoorAmbient = Color3.fromRGB(160, 165, 175),
	ColorShift_Top = Color3.fromRGB(255, 245, 225),
	ColorShift_Bottom = Color3.fromRGB(0, 0, 0),
	EnvironmentDiffuseScale = 1.0,
	EnvironmentSpecularScale = 0.25,
	ShadowSoftness = 0.25,
}, {
	Density = 0.20,
	Offset = 0.15,
	Color = Color3.fromRGB(180, 225, 255),
	Decay = Color3.fromRGB(125, 155, 185),
	Haze = 0.45,
	Glare = 0.12,
}, {
	Brightness = 0.02,
	Contrast = 0.12,
	Saturation = 0.30,
	TintColor = Color3.fromRGB(255, 253, 245),
}, {
	Intensity = 0.70,
	Size = 22,
	Threshold = 1.75,
}, {
	Intensity = 0.07,
	Spread = 0.58,
})

-- Cherry Lagoon: Relaxing pastel twilight sanctuary
local CHERRY_LAGOON_PRESET: BiomePreset = createPreset({
	Brightness = 2.30,
	ClockTime = 17.2,
	Ambient = Color3.fromRGB(155, 140, 170),
	OutdoorAmbient = Color3.fromRGB(180, 160, 195),
	ColorShift_Top = Color3.fromRGB(255, 215, 225),
	ColorShift_Bottom = Color3.fromRGB(15, 10, 20),
	EnvironmentDiffuseScale = 1.0,
	EnvironmentSpecularScale = 0.25,
	ShadowSoftness = 0.30,
}, {
	Density = 0.28,
	Offset = 0.25,
	Color = Color3.fromRGB(240, 190, 220),
	Decay = Color3.fromRGB(175, 130, 185),
	Haze = 0.80,
	Glare = 0.25,
}, {
	Brightness = 0.03,
	Contrast = 0.10,
	Saturation = 0.35,
	TintColor = Color3.fromRGB(255, 235, 245),
}, {
	Intensity = 1.10,
	Size = 28,
	Threshold = 1.50,
}, {
	Intensity = 0.12,
	Spread = 0.70,
})

-- Whispering Cove: Mysterious glowing sea grotto
local WHISPERING_COVE_PRESET: BiomePreset = createPreset({
	Brightness = 2.10,
	ClockTime = 18.0,
	Ambient = Color3.fromRGB(110, 145, 165),
	OutdoorAmbient = Color3.fromRGB(120, 165, 185),
	ColorShift_Top = Color3.fromRGB(180, 240, 255),
	ColorShift_Bottom = Color3.fromRGB(5, 20, 25),
	EnvironmentDiffuseScale = 0.9,
	EnvironmentSpecularScale = 0.30,
	ShadowSoftness = 0.35,
}, {
	Density = 0.35,
	Offset = 0.30,
	Color = Color3.fromRGB(120, 220, 230),
	Decay = Color3.fromRGB(80, 140, 170),
	Haze = 1.20,
	Glare = 0.20,
}, {
	Brightness = -0.02,
	Contrast = 0.16,
	Saturation = 0.32,
	TintColor = Color3.fromRGB(225, 250, 255),
}, {
	Intensity = 1.25,
	Size = 30,
	Threshold = 1.40,
}, {
	Intensity = 0.09,
	Spread = 0.65,
})

-- Smuggler's Atoll: Lazy golden sunset sandbars
local SMUGGLERS_ATOLL_PRESET: BiomePreset = createPreset({
	Brightness = 2.50,
	ClockTime = 16.5,
	Ambient = Color3.fromRGB(155, 135, 120),
	OutdoorAmbient = Color3.fromRGB(180, 155, 135),
	ColorShift_Top = Color3.fromRGB(255, 200, 150),
	ColorShift_Bottom = Color3.fromRGB(10, 5, 0),
	EnvironmentDiffuseScale = 1.0,
	EnvironmentSpecularScale = 0.25,
	ShadowSoftness = 0.25,
}, {
	Density = 0.25,
	Offset = 0.20,
	Color = Color3.fromRGB(255, 205, 160),
	Decay = Color3.fromRGB(180, 120, 90),
	Haze = 0.70,
	Glare = 0.35,
}, {
	Brightness = 0.02,
	Contrast = 0.14,
	Saturation = 0.32,
	TintColor = Color3.fromRGB(255, 240, 220),
}, {
	Intensity = 0.85,
	Size = 24,
	Threshold = 1.65,
}, {
	Intensity = 0.15,
	Spread = 0.75,
})

-- Desert Shoals: Bright sun-drenched dunes & wrecks
local DESERT_SHOALS_PRESET: BiomePreset = createPreset({
	Brightness = 2.95,
	ClockTime = 13.0,
	Ambient = Color3.fromRGB(160, 150, 135),
	OutdoorAmbient = Color3.fromRGB(190, 180, 165),
	ColorShift_Top = Color3.fromRGB(255, 250, 235),
	ColorShift_Bottom = Color3.fromRGB(0, 0, 0),
	EnvironmentDiffuseScale = 1.0,
	EnvironmentSpecularScale = 0.30,
	ShadowSoftness = 0.20,
}, {
	Density = 0.18,
	Offset = 0.10,
	Color = Color3.fromRGB(240, 225, 195),
	Decay = Color3.fromRGB(170, 145, 110),
	Haze = 0.35,
	Glare = 0.45,
}, {
	Brightness = 0.05,
	Contrast = 0.18,
	Saturation = 0.22,
	TintColor = Color3.fromRGB(255, 250, 235),
}, {
	Intensity = 0.90,
	Size = 20,
	Threshold = 1.70,
}, {
	Intensity = 0.18,
	Spread = 0.80,
})

-- Jungle Ruins: Lush overgrown emerald paradise
local JUNGLE_RUINS_PRESET: BiomePreset = createPreset({
	Brightness = 2.45,
	ClockTime = 12.5,
	Ambient = Color3.fromRGB(125, 155, 130),
	OutdoorAmbient = Color3.fromRGB(145, 180, 150),
	ColorShift_Top = Color3.fromRGB(245, 255, 225),
	ColorShift_Bottom = Color3.fromRGB(0, 10, 0),
	EnvironmentDiffuseScale = 1.0,
	EnvironmentSpecularScale = 0.20,
	ShadowSoftness = 0.25,
}, {
	Density = 0.32,
	Offset = 0.20,
	Color = Color3.fromRGB(160, 215, 175),
	Decay = Color3.fromRGB(100, 150, 115),
	Haze = 0.90,
	Glare = 0.10,
}, {
	Brightness = 0.01,
	Contrast = 0.15,
	Saturation = 0.40,
	TintColor = Color3.fromRGB(245, 255, 240),
}, {
	Intensity = 0.75,
	Size = 24,
	Threshold = 1.60,
}, {
	Intensity = 0.14,
	Spread = 0.70,
})

-- Pirate Fort: Moody craggy basalt fortress
local PIRATE_FORT_PRESET: BiomePreset = createPreset({
	Brightness = 2.15,
	ClockTime = 15.5,
	Ambient = Color3.fromRGB(115, 120, 130),
	OutdoorAmbient = Color3.fromRGB(130, 135, 145),
	ColorShift_Top = Color3.fromRGB(230, 220, 210),
	ColorShift_Bottom = Color3.fromRGB(10, 10, 10),
	EnvironmentDiffuseScale = 0.85,
	EnvironmentSpecularScale = 0.20,
	ShadowSoftness = 0.30,
}, {
	Density = 0.38,
	Offset = 0.20,
	Color = Color3.fromRGB(140, 150, 165),
	Decay = Color3.fromRGB(90, 95, 105),
	Haze = 1.10,
	Glare = 0.05,
}, {
	Brightness = -0.03,
	Contrast = 0.22,
	Saturation = 0.15,
	TintColor = Color3.fromRGB(240, 235, 235),
}, {
	Intensity = 0.95,
	Size = 22,
	Threshold = 1.45,
}, {
	Intensity = 0.04,
	Spread = 0.40,
})

-- Burnt Island: Volcanic abyss (Roslit & Trench vibe)
local BURNT_ISLAND_PRESET: BiomePreset = createPreset({
	Brightness = 2.00,
	ClockTime = 17.8,
	Ambient = Color3.fromRGB(120, 90, 85),
	OutdoorAmbient = Color3.fromRGB(135, 100, 90),
	ColorShift_Top = Color3.fromRGB(255, 150, 100),
	ColorShift_Bottom = Color3.fromRGB(20, 5, 0),
	EnvironmentDiffuseScale = 0.80,
	EnvironmentSpecularScale = 0.30,
	ShadowSoftness = 0.35,
}, {
	Density = 0.45,
	Offset = 0.35,
	Color = Color3.fromRGB(130, 90, 80),
	Decay = Color3.fromRGB(80, 50, 45),
	Haze = 1.50,
	Glare = 0.25,
}, {
	Brightness = -0.04,
	Contrast = 0.25,
	Saturation = 0.30,
	TintColor = Color3.fromRGB(255, 215, 195),
}, {
	Intensity = 1.40,
	Size = 32,
	Threshold = 1.30,
}, {
	Intensity = 0.03,
	Spread = 0.35,
})

local PRESETS: { [string]: BiomePreset } = {
	OpenSea = OPEN_SEA_PRESET,
	HarborBay = HARBOR_BAY_PRESET,
	CherryLagoon = CHERRY_LAGOON_PRESET,
	WhisperingCove = WHISPERING_COVE_PRESET,
	SmugglersAtoll = SMUGGLERS_ATOLL_PRESET,
	DesertShoals = DESERT_SHOALS_PRESET,
	JungleRuins = JUNGLE_RUINS_PRESET,
	PirateFort = PIRATE_FORT_PRESET,
	BurntIsland = BURNT_ISLAND_PRESET,

	-- Spaced and alternate aliases matching architectural plan naming
	["Open Sea"] = OPEN_SEA_PRESET,
	["Harbor Bay"] = HARBOR_BAY_PRESET,
	["Cherry Lagoon"] = CHERRY_LAGOON_PRESET,
	["Whispering Cove"] = WHISPERING_COVE_PRESET,
	["Smuggler's Atoll"] = SMUGGLERS_ATOLL_PRESET,
	["Smugglers Atoll"] = SMUGGLERS_ATOLL_PRESET,
	["Desert Shoals"] = DESERT_SHOALS_PRESET,
	["Desert Island"] = DESERT_SHOALS_PRESET,
	["Jungle Ruins"] = JUNGLE_RUINS_PRESET,
	["Jungle Island"] = JUNGLE_RUINS_PRESET,
	["Pirate Fort"] = PIRATE_FORT_PRESET,
	["Pirate Fort Bastion"] = PIRATE_FORT_PRESET,
	["Burnt Island"] = BURNT_ISLAND_PRESET,
	["Kraken Deep"] = BURNT_ISLAND_PRESET,

	-- Module/builder aliases
	HarborIsland = HARBOR_BAY_PRESET,
	CherryIsland = CHERRY_LAGOON_PRESET,
	WhisperingCoveIsland = WHISPERING_COVE_PRESET,
	SmugglersAtollIsland = SMUGGLERS_ATOLL_PRESET,
	DesertIsland = DESERT_SHOALS_PRESET,
	JungleIsland = JUNGLE_RUINS_PRESET,
	PirateFortIsland = PIRATE_FORT_PRESET,
}

--------------------------------------------------------------------------------
-- Island Geographical Zones (§2.2 of KRAKEN-SEAS-MAP-ARCHITECTURE-PLAN.md)
--------------------------------------------------------------------------------

-- Zone centers mirror the §1 island coordinate calibration
-- (SPEC-ARCHIPELAGO-MODERNIZATION); core/transition radii are the previous
-- values scaled by the 1.732× linear grid factor to cover the 3×-area
-- footprints. Dev teleportPositions sit at each island's harbor-facing
-- shoreline approach (center offset toward Harbor Bay by half the larger
-- footprint dimension + 80 studs, same convention as DevCommandService /tp)
-- at a uniform open-air Y = 12 — island summits now reach Y 42-104, so
-- center teleports would embed characters in terraces.
local ZONES: { IslandZone } = {
	{
		name = "HarborBay",
		center = Vector3.new(-400, 0, 800),
		coreRadius = 606,
		transitionRadius = 693,
		teleportPosition = Vector3.new(-400, 12, 1490),
		preset = HARBOR_BAY_PRESET,
	},
	{
		name = "CherryLagoon",
		center = Vector3.new(1330, 0, -2320),
		coreRadius = 433,
		transitionRadius = 606,
		teleportPosition = Vector3.new(1040, 12, -1795),
		preset = CHERRY_LAGOON_PRESET,
	},
	{
		name = "WhisperingCove",
		center = Vector3.new(-2480, 0, 2530),
		coreRadius = 381,
		transitionRadius = 606,
		teleportPosition = Vector3.new(-2085, 12, 2200),
		preset = WHISPERING_COVE_PRESET,
	},
	{
		name = "SmugglersAtoll",
		center = Vector3.new(5140, 0, 450),
		coreRadius = 346,
		transitionRadius = 520,
		teleportPosition = Vector3.new(4670, 12, 480),
		preset = SMUGGLERS_ATOLL_PRESET,
	},
	{
		name = "DesertShoals",
		center = Vector3.new(6180, 0, -3700),
		coreRadius = 606,
		transitionRadius = 779,
		teleportPosition = Vector3.new(5505, 12, -3240),
		preset = DESERT_SHOALS_PRESET,
	},
	{
		name = "JungleRuins",
		center = Vector3.new(-3860, 0, -2660),
		coreRadius = 693,
		transitionRadius = 779,
		teleportPosition = Vector3.new(-3220, 12, -2020),
		preset = JUNGLE_RUINS_PRESET,
	},
	{
		name = "PirateFort",
		center = Vector3.new(-6290, 0, -5090),
		coreRadius = 485,
		transitionRadius = 693,
		teleportPosition = Vector3.new(-5835, 12, -4635),
		preset = PIRATE_FORT_PRESET,
	},
	{
		name = "BurntIsland",
		center = Vector3.new(3410, 0, -9590),
		coreRadius = 693,
		transitionRadius = 866,
		teleportPosition = Vector3.new(3115, 12, -8780),
		preset = BURNT_ISLAND_PRESET,
	},
}

--------------------------------------------------------------------------------
-- Pure Mathematical Interpolation
--------------------------------------------------------------------------------

local function lerpNumber(a: number, b: number, t: number): number
	return a + (b - a) * t
end

local function lerpColor3(a: Color3, b: Color3, t: number): Color3
	return a:Lerp(b, t)
end

local function clonePreset(p: BiomePreset): BiomePreset
	return createPreset({
		Brightness = p.Lighting.Brightness,
		ClockTime = p.Lighting.ClockTime,
		Ambient = p.Lighting.Ambient,
		OutdoorAmbient = p.Lighting.OutdoorAmbient,
		ColorShift_Top = p.Lighting.ColorShift_Top,
		ColorShift_Bottom = p.Lighting.ColorShift_Bottom,
		EnvironmentDiffuseScale = p.Lighting.EnvironmentDiffuseScale,
		EnvironmentSpecularScale = p.Lighting.EnvironmentSpecularScale,
		ShadowSoftness = p.Lighting.ShadowSoftness,
	}, {
		Density = p.Atmosphere.Density,
		Offset = p.Atmosphere.Offset,
		Color = p.Atmosphere.Color,
		Decay = p.Atmosphere.Decay,
		Haze = p.Atmosphere.Haze,
		Glare = p.Atmosphere.Glare,
	}, {
		Brightness = p.ColorCorrection.Brightness,
		Contrast = p.ColorCorrection.Contrast,
		Saturation = p.ColorCorrection.Saturation,
		TintColor = p.ColorCorrection.TintColor,
	}, {
		Intensity = p.Bloom.Intensity,
		Size = p.Bloom.Size,
		Threshold = p.Bloom.Threshold,
	}, {
		Intensity = p.SunRays.Intensity,
		Spread = p.SunRays.Spread,
	})
end

local function lerpPreset(a: BiomePreset, b: BiomePreset, t: number): BiomePreset
	local clampedT = math.clamp(t, 0, 1)
	return createPreset({
		Brightness = lerpNumber(a.Lighting.Brightness, b.Lighting.Brightness, clampedT),
		ClockTime = lerpNumber(a.Lighting.ClockTime, b.Lighting.ClockTime, clampedT),
		Ambient = lerpColor3(a.Lighting.Ambient, b.Lighting.Ambient, clampedT),
		OutdoorAmbient = lerpColor3(a.Lighting.OutdoorAmbient, b.Lighting.OutdoorAmbient, clampedT),
		ColorShift_Top = lerpColor3(a.Lighting.ColorShift_Top, b.Lighting.ColorShift_Top, clampedT),
		ColorShift_Bottom = lerpColor3(a.Lighting.ColorShift_Bottom, b.Lighting.ColorShift_Bottom, clampedT),
		EnvironmentDiffuseScale = lerpNumber(
			a.Lighting.EnvironmentDiffuseScale,
			b.Lighting.EnvironmentDiffuseScale,
			clampedT
		),
		EnvironmentSpecularScale = lerpNumber(
			a.Lighting.EnvironmentSpecularScale,
			b.Lighting.EnvironmentSpecularScale,
			clampedT
		),
		ShadowSoftness = lerpNumber(a.Lighting.ShadowSoftness, b.Lighting.ShadowSoftness, clampedT),
	}, {
		Density = lerpNumber(a.Atmosphere.Density, b.Atmosphere.Density, clampedT),
		Offset = lerpNumber(a.Atmosphere.Offset, b.Atmosphere.Offset, clampedT),
		Color = lerpColor3(a.Atmosphere.Color, b.Atmosphere.Color, clampedT),
		Decay = lerpColor3(a.Atmosphere.Decay, b.Atmosphere.Decay, clampedT),
		Haze = lerpNumber(a.Atmosphere.Haze, b.Atmosphere.Haze, clampedT),
		Glare = lerpNumber(a.Atmosphere.Glare, b.Atmosphere.Glare, clampedT),
	}, {
		Brightness = lerpNumber(a.ColorCorrection.Brightness, b.ColorCorrection.Brightness, clampedT),
		Contrast = lerpNumber(a.ColorCorrection.Contrast, b.ColorCorrection.Contrast, clampedT),
		Saturation = lerpNumber(a.ColorCorrection.Saturation, b.ColorCorrection.Saturation, clampedT),
		TintColor = lerpColor3(a.ColorCorrection.TintColor, b.ColorCorrection.TintColor, clampedT),
	}, {
		Intensity = lerpNumber(a.Bloom.Intensity, b.Bloom.Intensity, clampedT),
		Size = lerpNumber(a.Bloom.Size, b.Bloom.Size, clampedT),
		Threshold = lerpNumber(a.Bloom.Threshold, b.Bloom.Threshold, clampedT),
	}, {
		Intensity = lerpNumber(a.SunRays.Intensity, b.SunRays.Intensity, clampedT),
		Spread = lerpNumber(a.SunRays.Spread, b.SunRays.Spread, clampedT),
	})
end

--- Normalizes a lookup query string (removes spaces, underscores, hyphens, and quotes).
local function normalizeName(name: string): string
	return string.lower(string.gsub(name, "[%s_'-]", ""))
end

--- Resolves a string query to a BiomePreset, defaulting to OPEN_SEA_PRESET.
local function resolvePreset(query: string): BiomePreset
	local direct = PRESETS[query]
	if direct ~= nil then
		return direct
	end

	local norm = normalizeName(query)
	for key, preset in PRESETS do
		if normalizeName(key) == norm then
			return preset
		end
	end

	return OPEN_SEA_PRESET
end

--- Pure spatial blend evaluation. Calculates distance to the 8 island centers
--- and returns the blended target preset, the dominant biome name, and the blend weight.
local function evaluatePosition(pos: Vector3): (BiomePreset, string, number)
	local highestWeight = 0
	local dominantZone: IslandZone? = nil

	for _, zone in ZONES do
		local dx = pos.X - zone.center.X
		local dz = pos.Z - zone.center.Z
		local dist = math.sqrt(dx * dx + dz * dz)

		local weight = 0
		if dist <= zone.coreRadius then
			weight = 1.0
		elseif dist < zone.coreRadius + zone.transitionRadius then
			local alpha = (dist - zone.coreRadius) / zone.transitionRadius
			local smoothAlpha = alpha * alpha * (3 - 2 * alpha) -- Smoothstep
			weight = 1.0 - smoothAlpha
		end

		if weight > highestWeight then
			highestWeight = weight
			dominantZone = zone
		end
	end

	if dominantZone ~= nil and highestWeight > 0 then
		local blended = lerpPreset(OPEN_SEA_PRESET, dominantZone.preset, highestWeight)
		local biomeName = if highestWeight >= 0.5 then dominantZone.name else "OpenSea"
		return blended, biomeName, highestWeight
	end

	return OPEN_SEA_PRESET, "OpenSea", 0
end

--------------------------------------------------------------------------------
-- Controller State & Roblox Engine Bindings
--------------------------------------------------------------------------------

local AtmosphereController = {
	Presets = PRESETS,
	Zones = ZONES,
}

local isInitialized = false
local forcedBiome: string? = nil
local activeBiomeName = "OpenSea"
local currentPreset: BiomePreset = clonePreset(OPEN_SEA_PRESET)

-- Post-processing & sky/cloud instance references
local lightingService: Lighting? = nil
local atmosphereInstance: Atmosphere? = nil
local colorCorrectionInstance: ColorCorrectionEffect? = nil
local bloomInstance: BloomEffect? = nil
local sunRaysInstance: SunRaysEffect? = nil
local cloudsInstance: Clouds? = nil
local lastAppliedPreset: BiomePreset? = nil
local lastAppliedStorm = -1
local stormIntensity = 0
local targetStormIntensity = 0

local STORM_PRESET: BiomePreset = createPreset({
	Brightness = 1.25,
	ClockTime = 17.6,
	Ambient = Color3.fromRGB(58, 66, 82),
	OutdoorAmbient = Color3.fromRGB(72, 82, 98),
	ColorShift_Top = Color3.fromRGB(110, 126, 150),
	ColorShift_Bottom = Color3.fromRGB(12, 18, 28),
	EnvironmentDiffuseScale = 0.65,
	EnvironmentSpecularScale = 0.45,
	ShadowSoftness = 0.45,
}, {
	Density = 0.56,
	Offset = 0.28,
	Color = Color3.fromRGB(78, 92, 114),
	Decay = Color3.fromRGB(40, 48, 64),
	Haze = 2.2,
	Glare = 0.05,
}, {
	Brightness = -0.06,
	Contrast = 0.22,
	Saturation = -0.18,
	TintColor = Color3.fromRGB(192, 208, 232),
}, {
	Intensity = 0.9,
	Size = 26,
	Threshold = 1.4,
}, {
	Intensity = 0.02,
	Spread = 0.3,
})

local DIRTY_EPSILON = 0.002

local function colorNear(a: Color3, b: Color3): boolean
	return math.abs(a.R - b.R) < DIRTY_EPSILON
		and math.abs(a.G - b.G) < DIRTY_EPSILON
		and math.abs(a.B - b.B) < DIRTY_EPSILON
end

local function presetsNear(a: BiomePreset, b: BiomePreset): boolean
	return math.abs(a.Lighting.Brightness - b.Lighting.Brightness) < DIRTY_EPSILON
		and math.abs(a.Lighting.ClockTime - b.Lighting.ClockTime) < DIRTY_EPSILON
		and colorNear(a.Lighting.Ambient, b.Lighting.Ambient)
		and colorNear(a.Lighting.OutdoorAmbient, b.Lighting.OutdoorAmbient)
		and math.abs(a.Atmosphere.Density - b.Atmosphere.Density) < DIRTY_EPSILON
		and colorNear(a.Atmosphere.Color, b.Atmosphere.Color)
		and math.abs(a.ColorCorrection.Saturation - b.ColorCorrection.Saturation) < DIRTY_EPSILON
		and colorNear(a.ColorCorrection.TintColor, b.ColorCorrection.TintColor)
		and math.abs(a.Bloom.Intensity - b.Bloom.Intensity) < DIRTY_EPSILON
		and math.abs(a.SunRays.Intensity - b.SunRays.Intensity) < DIRTY_EPSILON
end

local function applyClouds(biomeName: string, storm: number)
	local clouds = cloudsInstance
	if clouds == nil then
		return
	end
	local baseCover = 0.42
	local baseDensity = 0.45
	local baseColor = Color3.fromRGB(252, 248, 242)
	if biomeName == "CherryLagoon" then
		baseCover = 0.48
		baseColor = Color3.fromRGB(255, 224, 236)
	elseif biomeName == "DesertShoals" then
		baseCover = 0.24
		baseDensity = 0.35
	elseif biomeName == "BurntIsland" or biomeName == "PirateFort" then
		baseCover = 0.68
		baseDensity = 0.65
		baseColor = Color3.fromRGB(168, 152, 150)
	elseif biomeName == "WhisperingCove" or biomeName == "JungleRuins" then
		baseCover = 0.56
		baseDensity = 0.58
		baseColor = Color3.fromRGB(218, 236, 232)
	end

	clouds.Cover = lerpNumber(baseCover, 0.92, storm)
	clouds.Density = lerpNumber(baseDensity, 0.88, storm)
	clouds.Color = lerpColor3(baseColor, Color3.fromRGB(78, 88, 108), storm)
end

local function applyToLighting(preset: BiomePreset)
	if lightingService == nil then
		return
	end

	if
		lastAppliedPreset ~= nil
		and math.abs(lastAppliedStorm - stormIntensity) < DIRTY_EPSILON
		and presetsNear(lastAppliedPreset, preset)
	then
		return -- Dirty-epsilon guard: skip redundant writes on stationary frames
	end

	lastAppliedPreset = clonePreset(preset)
	lastAppliedStorm = stormIntensity

	lightingService.Brightness = preset.Lighting.Brightness
	lightingService.ClockTime = preset.Lighting.ClockTime
	lightingService.Ambient = preset.Lighting.Ambient
	lightingService.OutdoorAmbient = preset.Lighting.OutdoorAmbient
	lightingService.ColorShift_Top = preset.Lighting.ColorShift_Top
	lightingService.ColorShift_Bottom = preset.Lighting.ColorShift_Bottom
	lightingService.EnvironmentDiffuseScale = preset.Lighting.EnvironmentDiffuseScale
	lightingService.EnvironmentSpecularScale = preset.Lighting.EnvironmentSpecularScale
	lightingService.ShadowSoftness = preset.Lighting.ShadowSoftness

	if atmosphereInstance ~= nil then
		atmosphereInstance.Density = preset.Atmosphere.Density
		atmosphereInstance.Offset = preset.Atmosphere.Offset
		atmosphereInstance.Color = preset.Atmosphere.Color
		atmosphereInstance.Decay = preset.Atmosphere.Decay
		atmosphereInstance.Haze = preset.Atmosphere.Haze
		atmosphereInstance.Glare = preset.Atmosphere.Glare
	end

	if colorCorrectionInstance ~= nil then
		colorCorrectionInstance.Brightness = preset.ColorCorrection.Brightness
		colorCorrectionInstance.Contrast = preset.ColorCorrection.Contrast
		colorCorrectionInstance.Saturation = preset.ColorCorrection.Saturation
		colorCorrectionInstance.TintColor = preset.ColorCorrection.TintColor
	end

	if bloomInstance ~= nil then
		bloomInstance.Intensity = preset.Bloom.Intensity
		bloomInstance.Size = preset.Bloom.Size
		bloomInstance.Threshold = preset.Bloom.Threshold
	end

	if sunRaysInstance ~= nil then
		sunRaysInstance.Intensity = preset.SunRays.Intensity
		sunRaysInstance.Spread = preset.SunRays.Spread
	end

	applyClouds(activeBiomeName, stormIntensity)
end

local function setupLightingInstances()
	local success, lighting = pcall(function()
		return game:GetService("Lighting")
	end)
	if not success or lighting == nil then
		return
	end
	lightingService = lighting

	-- Apply daytime baseline parameters (§3.2)
	pcall(function()
		lighting.LightingStyle = Enum.LightingStyle.Soft
	end)
	lighting.Brightness = 2.65
	lighting.ClockTime = 13.5
	lighting.GeographicLatitude = 25
	lighting.Ambient = Color3.fromRGB(140, 145, 155)
	lighting.OutdoorAmbient = Color3.fromRGB(160, 165, 175)
	lighting.ColorShift_Top = Color3.fromRGB(255, 245, 225)
	lighting.ColorShift_Bottom = Color3.fromRGB(0, 0, 0)
	lighting.EnvironmentDiffuseScale = 1.0
	lighting.EnvironmentSpecularScale = 0.25
	lighting.GlobalShadows = true
	lighting.ShadowSoftness = 0.25

	-- Atmosphere instance
	local existingAtmosphere = lighting:FindFirstChildOfClass("Atmosphere")
	if existingAtmosphere ~= nil then
		atmosphereInstance = existingAtmosphere
	else
		local atmo = Instance.new("Atmosphere")
		atmo.Name = "Atmosphere"
		atmo.Parent = lighting
		atmosphereInstance = atmo
	end

	-- ColorCorrectionEffect instance
	local existingCc = lighting:FindFirstChildOfClass("ColorCorrectionEffect")
	if existingCc ~= nil then
		colorCorrectionInstance = existingCc
	else
		local cc = Instance.new("ColorCorrectionEffect")
		cc.Name = "ColorCorrection"
		cc.Parent = lighting
		colorCorrectionInstance = cc
	end

	-- BloomEffect instance
	local existingBloom = lighting:FindFirstChildOfClass("BloomEffect")
	if existingBloom ~= nil then
		bloomInstance = existingBloom
	else
		local bloom = Instance.new("BloomEffect")
		bloom.Name = "Bloom"
		bloom.Parent = lighting
		bloomInstance = bloom
	end

	-- SunRaysEffect instance
	local existingSunRays = lighting:FindFirstChildOfClass("SunRaysEffect")
	if existingSunRays ~= nil then
		sunRaysInstance = existingSunRays
	else
		local sunRays = Instance.new("SunRaysEffect")
		sunRays.Name = "SunRays"
		sunRays.Parent = lighting
		sunRaysInstance = sunRays
	end

	-- Sky instance (procedural celestial bodies + clean horizon for Atmosphere haze)
	if lighting:FindFirstChildOfClass("Sky") == nil then
		local sky = Instance.new("Sky")
		sky.Name = "KrakenSky"
		sky.CelestialBodiesShown = true
		sky.SunAngularSize = 18
		sky.MoonAngularSize = 12
		sky.StarCount = 2400
		sky.Parent = lighting
	end

	-- Dynamic Terrain Clouds (biome- and storm-reactive)
	pcall(function()
		local ws = game:GetService("Workspace")
		local terrain = ws:FindFirstChildOfClass("Terrain")
		if terrain ~= nil then
			local existingClouds = terrain:FindFirstChildOfClass("Clouds")
			if existingClouds ~= nil then
				cloudsInstance = existingClouds
			else
				local clouds = Instance.new("Clouds")
				clouds.Name = "KrakenClouds"
				clouds.Cover = 0.42
				clouds.Density = 0.45
				clouds.Color = Color3.fromRGB(252, 248, 242)
				clouds.Parent = terrain
				cloudsInstance = clouds
			end
		end
	end)

	lastAppliedPreset = nil
	lastAppliedStorm = -1
	applyToLighting(OPEN_SEA_PRESET)
end

local function getPlayerPosition(): Vector3?
	local ok, players = pcall(function()
		return game:GetService("Players")
	end)
	if not ok or players == nil then
		return nil
	end

	local localPlayer = players.LocalPlayer
	if localPlayer ~= nil and localPlayer.Character ~= nil then
		local primary = localPlayer.Character.PrimaryPart
		if primary ~= nil then
			return primary.Position
		end
	end

	-- Fallback to camera
	local okCam, workspaceService = pcall(function()
		return game:GetService("Workspace")
	end)
	if okCam and workspaceService ~= nil and workspaceService.CurrentCamera ~= nil then
		return workspaceService.CurrentCamera.CFrame.Position
	end

	return nil
end

local function updateFrame(dt: number)
	local targetPreset: BiomePreset
	local targetName: string

	if forcedBiome ~= nil then
		targetPreset = resolvePreset(forcedBiome)
		targetName = forcedBiome
	else
		local pos = getPlayerPosition()
		if pos ~= nil then
			local evaluated, dominantName = evaluatePosition(pos)
			targetPreset = evaluated
			targetName = dominantName
		else
			targetPreset = OPEN_SEA_PRESET
			targetName = "OpenSea"
		end
	end

	activeBiomeName = targetName

	-- Read server-driven StormIntensity attribute if present
	pcall(function()
		local ws = game:GetService("Workspace")
		local attr = ws:GetAttribute("StormIntensity")
		if type(attr) == "number" then
			targetStormIntensity = math.clamp(attr, 0, 1)
		end
	end)

	-- Exponential blend over time for butter-smooth visual continuity
	local blendRate = 3.0 -- Complete transition within ~1.5 - 2 seconds
	local stepT = math.clamp(dt * blendRate, 0, 1)
	stormIntensity = lerpNumber(stormIntensity, targetStormIntensity, math.clamp(dt * 1.8, 0, 1))
	local effectiveTarget = if stormIntensity > 0.005
		then lerpPreset(targetPreset, STORM_PRESET, stormIntensity)
		else targetPreset
	currentPreset = lerpPreset(currentPreset, effectiveTarget, stepT)

	applyToLighting(currentPreset)
end

local function setupDevTeleports()
	local okUis, uis = pcall(function()
		return game:GetService("UserInputService")
	end)
	local okRun, runService = pcall(function()
		return game:GetService("RunService")
	end)

	if not okUis or uis == nil or not okRun or runService == nil then
		return
	end

	-- Dev keybinds active in Studio or for rapid local testing
	if not runService:IsStudio() then
		return
	end

	local keyToZoneIndex: { [Enum.KeyCode]: number } = {
		[Enum.KeyCode.One] = 1,
		[Enum.KeyCode.Two] = 2,
		[Enum.KeyCode.Three] = 3,
		[Enum.KeyCode.Four] = 4,
		[Enum.KeyCode.Five] = 5,
		[Enum.KeyCode.Six] = 6,
		[Enum.KeyCode.Seven] = 7,
		[Enum.KeyCode.Eight] = 8,
		[Enum.KeyCode.KeypadOne] = 1,
		[Enum.KeyCode.KeypadTwo] = 2,
		[Enum.KeyCode.KeypadThree] = 3,
		[Enum.KeyCode.KeypadFour] = 4,
		[Enum.KeyCode.KeypadFive] = 5,
		[Enum.KeyCode.KeypadSix] = 6,
		[Enum.KeyCode.KeypadSeven] = 7,
		[Enum.KeyCode.KeypadEight] = 8,
	}

	uis.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if gameProcessed then
			return
		end

		if input.KeyCode == Enum.KeyCode.Zero or input.KeyCode == Enum.KeyCode.KeypadZero then
			AtmosphereController.teleportToBiome("OpenSea")
			return
		end

		local zoneIdx = keyToZoneIndex[input.KeyCode]
		if zoneIdx ~= nil then
			AtmosphereController.teleportToIsland(zoneIdx)
		end
	end)
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------

--- Initializes the AtmosphereController: creates/locates Lighting effects, sets baseline,
--- connects the frame blend loop, and binds Studio dev teleport keybinds.
function AtmosphereController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	setupLightingInstances()

	local okRun, runService = pcall(function()
		return game:GetService("RunService")
	end)
	if okRun and runService ~= nil then
		runService.RenderStepped:Connect(function(dt: number)
			updateFrame(dt)
		end)
	end

	setupDevTeleports()

	-- Listen for server KrakenState storm signals (non-blocking)
	task.spawn(function()
		local okRs, rs = pcall(function()
			return game:GetService("ReplicatedStorage")
		end)
		if not okRs or rs == nil then
			return
		end
		local remotes = rs:FindFirstChild("Remotes")
		if remotes == nil then
			remotes = rs:WaitForChild("Remotes", 10)
		end
		if remotes == nil then
			return
		end
		local krakenState = remotes:FindFirstChild("KrakenState") or remotes:WaitForChild("KrakenState", 10)
		if krakenState ~= nil and krakenState:IsA("RemoteEvent") then
			krakenState.OnClientEvent:Connect(function(payload: any)
				if type(payload) == "table" and type(payload.stormIntensity) == "number" then
					targetStormIntensity = math.clamp(payload.stormIntensity, 0, 1)
				end
			end)
		end
	end)
end

--- Sets a target storm weather override intensity (0 = clear biome air, 1 = full Kraken storm).
function AtmosphereController.setStormIntensity(intensity: number)
	targetStormIntensity = math.clamp(intensity, 0, 1)
end

--- Gets the current blended storm override intensity (0..1).
function AtmosphereController.getStormIntensity(): number
	return stormIntensity
end

--- Forces a specific biome preset override (e.g. "HarborBay", "CherryLagoon", "OpenSea").
--- Pass nil to return to dynamic player distance-based blending.
function AtmosphereController.setTargetBiome(biome: string?)
	forcedBiome = biome
end

--- Gets the currently forced biome override, or nil if using dynamic distance blending.
function AtmosphereController.getTargetBiome(): string?
	return forcedBiome
end

--- Gets the name of the currently dominant active biome.
function AtmosphereController.getCurrentBiome(): string
	return activeBiomeName
end

--- Returns the dictionary of all registered biome presets and aliases.
function AtmosphereController.getPresets(): { [string]: BiomePreset }
	return PRESETS
end

--- Retrieves a specific preset by biome name or alias.
function AtmosphereController.getPreset(name: string): BiomePreset?
	return PRESETS[name] or resolvePreset(name)
end

--- Returns the list of all 8 island geographical zones.
function AtmosphereController.getIslandZones(): { IslandZone }
	return ZONES
end

--- Evaluates a 3D position and returns the calculated blended preset, dominant biome name, and weight.
function AtmosphereController.evaluatePosition(pos: Vector3): (BiomePreset, string, number)
	return evaluatePosition(pos)
end

--- Teleports the local player's character to the specified biome center or dock location.
function AtmosphereController.teleportToBiome(biomeName: string): boolean
	if normalizeName(biomeName) == normalizeName("OpenSea") then
		local okPlr, players = pcall(function()
			return game:GetService("Players")
		end)
		if okPlr and players ~= nil and players.LocalPlayer ~= nil and players.LocalPlayer.Character ~= nil then
			local primary = players.LocalPlayer.Character.PrimaryPart
			if primary ~= nil then
				primary.CFrame = CFrame.new(0, 10, 0)
				print("[AtmosphereController] Dev teleported to Open Sea (0, 10, 0)")
				return true
			end
		end
		return false
	end

	local targetZone: IslandZone? = nil
	local norm = normalizeName(biomeName)
	for _, zone in ZONES do
		if normalizeName(zone.name) == norm then
			targetZone = zone
			break
		end
	end

	if targetZone == nil then
		return false
	end

	local okPlr, players = pcall(function()
		return game:GetService("Players")
	end)
	if okPlr and players ~= nil and players.LocalPlayer ~= nil and players.LocalPlayer.Character ~= nil then
		local primary = players.LocalPlayer.Character.PrimaryPart
		if primary ~= nil then
			primary.CFrame = CFrame.new(targetZone.teleportPosition)
			print(
				string.format(
					"[AtmosphereController] Dev teleported to %s at (%.0f, %.0f, %.0f)",
					targetZone.name,
					targetZone.teleportPosition.X,
					targetZone.teleportPosition.Y,
					targetZone.teleportPosition.Z
				)
			)
			return true
		end
	end

	return false
end

--- Teleports the local player's character to an island by index (1 to 8).
function AtmosphereController.teleportToIsland(index: number): boolean
	local zone = ZONES[index]
	if zone == nil then
		return false
	end
	return AtmosphereController.teleportToBiome(zone.name)
end

return AtmosphereController
