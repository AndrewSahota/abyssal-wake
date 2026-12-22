--!strict
-- LandmarkKit.luau
-- Pure Luau factory functions returning Models for the 8 soaring island landmarks (§2.2).
-- Reference: KRAKEN-SEAS-MAP-ARCHITECTURE-PLAN.md §2.2 & §3.2
-- SPEC-ARCHIPELAGO-MODERNIZATION.md §3 & Phase 2.3 (Claim C-22).
--
-- Phase 2.3 API (backward-compatible: the trailing `options` parameter is optional):
--   Every landmark factory accepts `options: LandmarkOptions?` whose `height` field
--   sets the landmark's vertical span in studs above the base CFrame (X/Z footprint
--   is preserved; only Y offsets/thicknesses stretch). Island builders pass
--   `height = ceilingY - baseCF.Y` so the summit lands exactly on the island's new
--   elevation ceiling (spec §1 coordinate table):
--     Harbor 56 | Cherry 42 | Whispering Cove 68 | Smuggler 26 | Desert 62
--     Jungle 88 | Pirate Fort 78 | Burnt 104
--   Omitting `options` reproduces the legacy pre-rescale landmark spans, so
--   ShowcaseGallery and existing call sites keep working unchanged.
--
-- Performance ceiling: All parts Anchored=true, decorative/canopy parts have
-- CastShadow=false and CanTouch/CanQuery=false. Part counts kept strictly <1,000
-- across all 9 factories (whole-archipelago budget <12,000 parts, spec §Goals).
-- Every landmark is climbable and explorable where appropriate.

local Palettes = require(script.Parent.Palettes)

export type Palette = Palettes.Palette
export type BrickColorPalette = Palettes.BrickColorPalette
export type BiomeId = Palettes.BiomeId

local LandmarkKit = {}

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

local function resolveBrickColors(palette: (Palette | BrickColorPalette)?, defaultBiome: BiomeId): BrickColorPalette
	if palette then
		if typeof((palette :: any).Ground) == "BrickColor" then
			return palette :: BrickColorPalette
		else
			return Palettes.toBrickColors(palette :: Palette)
		end
	end
	local defaultPal = (Palettes :: any)[defaultBiome] or Palettes.get(defaultBiome)
	return Palettes.toBrickColors(defaultPal)
end

type PartProps = {
	Name: string?,
	Size: Vector3,
	CFrame: CFrame,
	BrickColor: BrickColor?,
	Color: Color3?,
	Material: Enum.Material?,
	Transparency: number?,
	CanCollide: boolean?,
	CanTouch: boolean?,
	CanQuery: boolean?,
	CastShadow: boolean?,
	TopSurface: Enum.SurfaceType?,
	BottomSurface: Enum.SurfaceType?,
}

local function makePart(parent: Instance, props: PartProps): Part
	local part = Instance.new("Part")
	part.Name = props.Name or "Part"
	part.Size = props.Size
	part.CFrame = props.CFrame
	part.Anchored = true
	part.Material = props.Material or Enum.Material.SmoothPlastic
	part.Transparency = props.Transparency or 0
	part.CanCollide = if props.CanCollide ~= nil then props.CanCollide else true
	part.CanTouch = if props.CanTouch ~= nil then props.CanTouch else true
	part.CanQuery = if props.CanQuery ~= nil then props.CanQuery else true
	part.CastShadow = if props.CastShadow ~= nil then props.CastShadow else true
	part.TopSurface = props.TopSurface or Enum.SurfaceType.Smooth
	part.BottomSurface = props.BottomSurface or Enum.SurfaceType.Smooth

	if props.BrickColor then
		part.BrickColor = props.BrickColor
	elseif props.Color then
		part.Color = props.Color
	end

	part.Parent = parent
	return part
end

local function makeWedge(parent: Instance, props: PartProps): WedgePart
	local wedge = Instance.new("WedgePart")
	wedge.Name = props.Name or "Wedge"
	wedge.Size = props.Size
	wedge.CFrame = props.CFrame
	wedge.Anchored = true
	wedge.Material = props.Material or Enum.Material.SmoothPlastic
	wedge.Transparency = props.Transparency or 0
	wedge.CanCollide = if props.CanCollide ~= nil then props.CanCollide else true
	wedge.CanTouch = if props.CanTouch ~= nil then props.CanTouch else true
	wedge.CanQuery = if props.CanQuery ~= nil then props.CanQuery else true
	wedge.CastShadow = if props.CastShadow ~= nil then props.CastShadow else true
	wedge.TopSurface = props.TopSurface or Enum.SurfaceType.Smooth
	wedge.BottomSurface = props.BottomSurface or Enum.SurfaceType.Smooth

	if props.BrickColor then
		wedge.BrickColor = props.BrickColor
	elseif props.Color then
		wedge.Color = props.Color
	end

	wedge.Parent = parent
	return wedge
end

local function makeTruss(parent: Instance, props: PartProps): TrussPart
	local truss = Instance.new("TrussPart")
	truss.Name = props.Name or "Ladder"
	truss.Size = props.Size
	truss.CFrame = props.CFrame
	truss.Anchored = true
	truss.Material = props.Material or Enum.Material.SmoothPlastic
	truss.Transparency = props.Transparency or 0
	truss.CanCollide = true
	truss.CanTouch = true
	truss.CanQuery = true
	truss.CastShadow = if props.CastShadow ~= nil then props.CastShadow else false

	if props.BrickColor then
		truss.BrickColor = props.BrickColor
	elseif props.Color then
		truss.Color = props.Color
	end

	truss.Parent = parent
	return truss
end

local function makePointLight(parent: Instance, color: Color3, brightness: number, range: number): PointLight
	local light = Instance.new("PointLight")
	light.Color = color
	light.Brightness = brightness
	light.Range = range
	light.Shadows = false
	light.Parent = parent
	return light
end

local function makeSpotLight(
	parent: Instance,
	color: Color3,
	brightness: number,
	range: number,
	angle: number
): SpotLight
	local light = Instance.new("SpotLight")
	light.Color = color
	light.Brightness = brightness
	light.Range = range
	light.Angle = angle
	light.Shadows = false
	light.Parent = parent
	return light
end

--------------------------------------------------------------------------------
-- Phase 2.3 vertical scaling (SPEC-ARCHIPELAGO-MODERNIZATION, Claim C-22)
--------------------------------------------------------------------------------

-- Optional trailing parameter for every landmark factory. `height` is the target
-- vertical span in studs from the base CFrame to the landmark's top surface; nil
-- reproduces the legacy span. Clamped to [10, 160] to keep layouts walkable.
export type LandmarkOptions = {
	height: number?,
}

-- Cannon Battery extras (see createCannonBattery below).
export type CannonBatteryOptions = LandmarkOptions & {
	cannonCount: number?, -- 1-4 emplacements, default 3
}

local MIN_LANDMARK_HEIGHT = 10
local MAX_LANDMARK_HEIGHT = 160

-- Canonical legacy spans (studs above the base CFrame) used when options.height is nil.
local LIGHTHOUSE_DEFAULT_HEIGHT = 83 -- SpirePinnacle top
local BLOSSOM_DEFAULT_HEIGHT = 65 -- canopy crest top
local GROTTO_ARCHES_DEFAULT_HEIGHT = 49 -- summit spire crest top
local WATCHTOWER_DEFAULT_HEIGHT = 45.5 -- roof finial top
local SHIPWRECK_DEFAULT_HEIGHT = 68 -- pennant masthead top
local PYRAMID_DEFAULT_HEIGHT = 85 -- ruin monolith top
local SKULL_BASTION_DEFAULT_HEIGHT = 66 -- skull crest spire top
local VOLCANIC_SPIRE_DEFAULT_HEIGHT = 99 -- crater rim crag top
local CANNON_BATTERY_DEFAULT_HEIGHT = 26 -- rampart merlon crown top

-- Stretches a finished landmark model vertically about its base CFrame so its
-- summit reaches the island's elevation ceiling. Y offsets and Y thicknesses
-- scale by k; the X/Z footprint is untouched so island builders keep their
-- planned footprints and part budgets. Rotated accents (tilted masts, boughs,
-- wedges) keep their orientation; small shear seams are acceptable dressing.
local function applyVerticalScale(model: Model, baseCF: CFrame, targetHeight: number, defaultHeight: number)
	local k = math.clamp(targetHeight, MIN_LANDMARK_HEIGHT, MAX_LANDMARK_HEIGHT) / defaultHeight
	if math.abs(k - 1) < 0.001 then
		return
	end
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			local rel = baseCF:ToObjectSpace(part.CFrame)
			part.CFrame = baseCF * CFrame.new(rel.Position.X, rel.Position.Y * k, rel.Position.Z) * rel.Rotation
			part.Size = Vector3.new(part.Size.X, part.Size.Y * k, part.Size.Z)
		end
	end
end

--------------------------------------------------------------------------------
-- 1. Grand Harbor Lighthouse (Y: 82)
-- Base hill Y: 2-32, Lighthouse stands ~82 studs tall to beam top.
-- Walkable stairs/platforms spiral up to observation deck; rotating warm beam light.
--------------------------------------------------------------------------------

-- Phase 2.3: `options.height` (studs above the base CFrame) scales the tower so its
-- spire lands on the Harbor ceiling (Y: 56); nil keeps the legacy Y: 83 span.
function LandmarkKit.createLighthouse(
	cframe: CFrame?,
	palette: (Palette | BrickColorPalette)?,
	options: LandmarkOptions?
): Model
	local baseCF = cframe or CFrame.new()
	local colors = resolveBrickColors(palette, "HarborBay")
	local targetHeight = (options and options.height) or LIGHTHOUSE_DEFAULT_HEIGHT

	local model = Instance.new("Model")
	model.Name = "GrandHarborLighthouse"

	-- Root Part
	local root = makePart(model, {
		Name = "RootPart",
		Size = Vector3.new(32, 2, 32),
		CFrame = baseCF * CFrame.new(0, 1, 0),
		BrickColor = colors.PathRockTrim,
		TopSurface = Enum.SurfaceType.Studs,
	})
	model.PrimaryPart = root

	-- Foundation Plinth (tiered stone)
	makePart(model, {
		Name = "PlinthTier2",
		Size = Vector3.new(28, 4, 28),
		CFrame = baseCF * CFrame.new(0, 4, 0),
		BrickColor = colors.PathRockTrim,
		TopSurface = Enum.SurfaceType.Studs,
	})
	makePart(model, {
		Name = "PlinthTier3",
		Size = Vector3.new(24, 4, 24),
		CFrame = baseCF * CFrame.new(0, 8, 0),
		BrickColor = colors.PathRockTrim,
		TopSurface = Enum.SurfaceType.Studs,
	})

	-- Entry Portal (Doorway frame)
	makePart(model, {
		Name = "DoorPillarLeft",
		Size = Vector3.new(2, 8, 3),
		CFrame = baseCF * CFrame.new(-4, 14, 11),
		BrickColor = colors.StructuresWood,
	})
	makePart(model, {
		Name = "DoorPillarRight",
		Size = Vector3.new(2, 8, 3),
		CFrame = baseCF * CFrame.new(4, 14, 11),
		BrickColor = colors.StructuresWood,
	})
	makePart(model, {
		Name = "DoorLintel",
		Size = Vector3.new(10, 2, 3),
		CFrame = baseCF * CFrame.new(0, 19, 11),
		BrickColor = colors.StructuresWood,
	})

	-- Tapered Octagonal Tower Shaft (4 tiers)
	makePart(model, {
		Name = "ShaftTier1",
		Size = Vector3.new(18, 14, 18),
		CFrame = baseCF * CFrame.new(0, 17, 0),
		BrickColor = colors.PathRockTrim,
	})
	makePart(model, {
		Name = "ShaftBand1",
		Size = Vector3.new(18.4, 2, 18.4),
		CFrame = baseCF * CFrame.new(0, 24, 0),
		BrickColor = colors.InteractableAccent,
	})
	makePart(model, {
		Name = "ShaftTier2",
		Size = Vector3.new(15, 14, 15),
		CFrame = baseCF * CFrame.new(0, 31, 0),
		BrickColor = colors.PathRockTrim,
	})
	makePart(model, {
		Name = "ShaftBand2",
		Size = Vector3.new(15.4, 2, 15.4),
		CFrame = baseCF * CFrame.new(0, 38, 0),
		BrickColor = colors.InteractableAccent,
	})
	makePart(model, {
		Name = "ShaftTier3",
		Size = Vector3.new(13, 14, 13),
		CFrame = baseCF * CFrame.new(0, 45, 0),
		BrickColor = colors.PathRockTrim,
	})
	makePart(model, {
		Name = "ShaftTier4",
		Size = Vector3.new(11, 10, 11),
		CFrame = baseCF * CFrame.new(0, 57, 0),
		BrickColor = colors.PathRockTrim,
	})

	-- Corbel Cornice under observation deck
	makePart(model, {
		Name = "Corbel",
		Size = Vector3.new(16, 2, 16),
		CFrame = baseCF * CFrame.new(0, 63, 0),
		BrickColor = colors.StructuresWood,
	})

	-- Walkable Spiral Stairs & Landings wrapping the shaft
	-- 14 stepped platforms allowing smooth humanoid ascent without jumping
	local stairAngles = { 0, 30, 60, 95, 130, 165, 205, 245, 280, 315, 355, 395, 435, 470 }
	local baseRadius = 11.5
	for i, deg in stairAngles do
		local rad = math.rad(deg)
		local currentRadius = baseRadius - (i * 0.22)
		local x = math.cos(rad) * currentRadius
		local z = math.sin(rad) * currentRadius
		local y = 10 + (i * 3.7)

		makePart(model, {
			Name = "StairStep_" .. i,
			Size = Vector3.new(4.5, 1.2, 5),
			CFrame = baseCF * CFrame.new(x, y, z) * CFrame.Angles(0, -rad + math.rad(90), 0),
			BrickColor = colors.StructuresWood,
			TopSurface = Enum.SurfaceType.Studs,
		})
	end

	-- Observation Deck Gallery (Walkable floor at Y: 64)
	makePart(model, {
		Name = "ObservationDeckFloor",
		Size = Vector3.new(18, 2, 18),
		CFrame = baseCF * CFrame.new(0, 64, 0),
		BrickColor = colors.PathRockTrim,
		TopSurface = Enum.SurfaceType.Studs,
	})

	-- Observation Deck Safety Railings
	local railOffsets = {
		{ Vector3.new(0, 66.5, 8.5), Vector3.new(18, 3, 1) },
		{ Vector3.new(0, 66.5, -8.5), Vector3.new(18, 3, 1) },
		{ Vector3.new(8.5, 66.5, 0), Vector3.new(1, 3, 18) },
		{ Vector3.new(-8.5, 66.5, 0), Vector3.new(1, 3, 18) },
	}
	for i, r in railOffsets do
		makePart(model, {
			Name = "DeckRailing_" .. i,
			Size = r[2],
			CFrame = baseCF * CFrame.new(r[1]),
			BrickColor = colors.StructuresWood,
		})
	end

	-- Lantern Room Base & Glass
	makePart(model, {
		Name = "LanternRoomBase",
		Size = Vector3.new(10, 2, 10),
		CFrame = baseCF * CFrame.new(0, 66, 0),
		BrickColor = colors.StructuresWood,
	})
	makePart(model, {
		Name = "LanternGlass",
		Size = Vector3.new(9, 7, 9),
		CFrame = baseCF * CFrame.new(0, 70.5, 0),
		Material = Enum.Material.Glass,
		Transparency = 0.55,
		Color = Color3.fromRGB(220, 245, 255),
		CanCollide = false,
		CanTouch = false,
		CanQuery = false,
		CastShadow = false,
	})

	-- Lantern Room Roof Cap & Pinnacle Spire reaching Y: 82
	makePart(model, {
		Name = "LanternRoofCap",
		Size = Vector3.new(12, 3, 12),
		CFrame = baseCF * CFrame.new(0, 75.5, 0),
		BrickColor = colors.InteractableAccent,
	})
	makePart(model, {
		Name = "LanternDome",
		Size = Vector3.new(8, 2.5, 8),
		CFrame = baseCF * CFrame.new(0, 78, 0),
		BrickColor = colors.InteractableAccent,
	})
	makePart(model, {
		Name = "SpirePinnacle",
		Size = Vector3.new(1, 5, 1),
		CFrame = baseCF * CFrame.new(0, 80.5, 0),
		BrickColor = colors.InteractableAccent,
	})

	-- Rotating Warm Beam Light Assembly
	local lampCore = makePart(model, {
		Name = "LampCore",
		Size = Vector3.new(2, 3, 2),
		CFrame = baseCF * CFrame.new(0, 70.5, 0),
		BrickColor = colors.NeonElement,
		Material = Enum.Material.Neon,
		CanCollide = false,
		CanTouch = false,
		CanQuery = false,
		CastShadow = false,
	})
	makePointLight(lampCore, Color3.fromRGB(255, 235, 160), 3.5, 55)

	-- Rotator part for beam lights
	local rotator = makePart(model, {
		Name = "LightBeamRotator",
		Size = Vector3.new(2, 2, 2),
		CFrame = baseCF * CFrame.new(0, 70.5, 0),
		Transparency = 1,
		CanCollide = false,
		CanTouch = false,
		CanQuery = false,
		CastShadow = false,
	})
	local spot1 = makeSpotLight(rotator, Color3.fromRGB(255, 240, 180), 4, 120, 35)
	spot1.Face = Enum.NormalId.Front
	local spot2 = makeSpotLight(rotator, Color3.fromRGB(255, 240, 180), 4, 120, 35)
	spot2.Face = Enum.NormalId.Back

	-- Warm neon visual beam cones
	makePart(model, {
		Name = "VisualBeamFront",
		Size = Vector3.new(2, 2, 36),
		CFrame = baseCF * CFrame.new(0, 70.5, 19),
		Color = Color3.fromRGB(255, 245, 190),
		Material = Enum.Material.Neon,
		Transparency = 0.72,
		CanCollide = false,
		CanTouch = false,
		CanQuery = false,
		CastShadow = false,
	})
	makePart(model, {
		Name = "VisualBeamBack",
		Size = Vector3.new(2, 2, 36),
		CFrame = baseCF * CFrame.new(0, 70.5, -19),
		Color = Color3.fromRGB(255, 245, 190),
		Material = Enum.Material.Neon,
		Transparency = 0.72,
		CanCollide = false,
		CanTouch = false,
		CanQuery = false,
		CastShadow = false,
	})

	-- Phase 2.3: stretch the tower span so the spire lands on the requested summit height
	applyVerticalScale(model, baseCF, targetHeight, LIGHTHOUSE_DEFAULT_HEIGHT)

	-- Live beam rotation (server-side loop; avoiding Script.Source which is prohibited at runtime)
	if task and task.spawn then
		task.spawn(function()
			while rotator and rotator.Parent do
				rotator.CFrame = rotator.CFrame * CFrame.Angles(0, math.rad(0.75), 0)
				task.wait(0.03)
			end
		end)
	end

	return model
end

--------------------------------------------------------------------------------
-- 2. Ancient Pink Blossom Tree (Y: 65)
-- Giant organic gnarled trunk, climbable vine/ladder, bough lookout platform,
-- massive glowing blossom canopy and falling petal emitter.
--------------------------------------------------------------------------------

-- Phase 2.3: `options.height` (studs above the base CFrame) scales the tree so its
-- glowing canopy crest lands on the Cherry ceiling (Y: 42); nil keeps the legacy Y: 65 span.
function LandmarkKit.createBlossomTree(
	cframe: CFrame?,
	palette: (Palette | BrickColorPalette)?,
	options: LandmarkOptions?
): Model
	local baseCF = cframe or CFrame.new()
	local colors = resolveBrickColors(palette, "CherryLagoon")
	local targetHeight = (options and options.height) or BLOSSOM_DEFAULT_HEIGHT

	local model = Instance.new("Model")
	model.Name = "AncientPinkBlossomTree"

	-- Root Part
	local root = makePart(model, {
		Name = "RootPart",
		Size = Vector3.new(16, 2, 16),
		CFrame = baseCF * CFrame.new(0, 1, 0),
		BrickColor = colors.Ground,
	})
	model.PrimaryPart = root

	-- Buttress Roots (4 directions)
	local rootAngles = { 0, 90, 180, 270 }
	for i, deg in rootAngles do
		local rad = math.rad(deg)
		local offset = Vector3.new(math.cos(rad) * 7, 3, math.sin(rad) * 7)
		makeWedge(model, {
			Name = "ButtressRoot_" .. i,
			Size = Vector3.new(4, 6, 8),
			CFrame = baseCF * CFrame.new(offset) * CFrame.Angles(0, -rad + math.rad(90), 0),
			BrickColor = colors.StructuresWood,
		})
	end

	-- Giant Gnarled Trunk Segments (Curved organic ascent)
	makePart(model, {
		Name = "TrunkBase",
		Size = Vector3.new(11, 12, 11),
		CFrame = baseCF * CFrame.new(0, 7, 0) * CFrame.Angles(math.rad(4), math.rad(10), 0),
		BrickColor = colors.StructuresWood,
	})
	makePart(model, {
		Name = "TrunkMid",
		Size = Vector3.new(9, 14, 9),
		CFrame = baseCF * CFrame.new(1, 19, 0) * CFrame.Angles(math.rad(-6), math.rad(25), math.rad(4)),
		BrickColor = colors.StructuresWood,
	})
	makePart(model, {
		Name = "TrunkUpper",
		Size = Vector3.new(8, 12, 8),
		CFrame = baseCF * CFrame.new(0, 31, 1) * CFrame.Angles(math.rad(8), math.rad(-15), math.rad(-5)),
		BrickColor = colors.StructuresWood,
	})

	-- Explorable / Climbable Ladder (Vines & carved trunk notches up to Y: 32)
	makeTruss(model, {
		Name = "ClimbableVines",
		Size = Vector3.new(2, 32, 2),
		CFrame = baseCF * CFrame.new(-3.5, 17, 3.8),
		BrickColor = colors.InteractableAccent,
	})

	-- Bough Lookout Nest / Platform (Walkable at Y: 32)
	makePart(model, {
		Name = "BoughLookoutPlatform",
		Size = Vector3.new(9, 1.5, 9),
		CFrame = baseCF * CFrame.new(0, 32, 0),
		BrickColor = colors.StructuresWood,
		TopSurface = Enum.SurfaceType.Studs,
	})

	-- 3 Massive Sprawling Boughs
	local boughConfigs = {
		{ Vector3.new(7, 40, 5), CFrame.Angles(math.rad(20), math.rad(45), math.rad(-30)) },
		{ Vector3.new(-8, 41, 4), CFrame.Angles(math.rad(15), math.rad(-135), math.rad(28)) },
		{ Vector3.new(1, 42, -9), CFrame.Angles(math.rad(-35), math.rad(0), math.rad(15)) },
	}
	for i, cfg in boughConfigs do
		makePart(model, {
			Name = "MainBough_" .. i,
			Size = Vector3.new(5, 16, 5),
			CFrame = baseCF * CFrame.new(cfg[1]) * cfg[2],
			BrickColor = colors.StructuresWood,
		})
	end

	-- Stylized Glowing Blossom Canopy (Cloud-like puffs, CanCollide=false to avoid camera snags)
	local canopyClusters = {
		-- Central massive crown puff
		{ Vector3.new(0, 51, 0), Vector3.new(30, 14, 30), colors.Foliage },
		-- Top crest dome reaching Y: 65
		{ Vector3.new(0, 60, 0), Vector3.new(20, 10, 20), colors.Foliage },
		-- Outer overhanging blossom clusters
		{ Vector3.new(14, 46, 10), Vector3.new(16, 10, 16), colors.Foliage },
		{ Vector3.new(-15, 47, 8), Vector3.new(17, 11, 17), colors.Foliage },
		{ Vector3.new(2, 48, -16), Vector3.new(18, 11, 18), colors.Foliage },
		{ Vector3.new(-10, 49, -12), Vector3.new(14, 9, 14), colors.Foliage },
		{ Vector3.new(12, 50, -10), Vector3.new(15, 9, 15), colors.Foliage },
	}
	for i, c in canopyClusters do
		makePart(model, {
			Name = "BlossomCanopyPuff_" .. i,
			Size = c[2],
			CFrame = baseCF * CFrame.new(c[1]),
			BrickColor = c[3],
			CanCollide = false,
			CanTouch = false,
			CanQuery = false,
			CastShadow = false,
		})
	end

	-- Interior Glowing Blossom Orbs & Ambient Light
	local glowNodes = {
		Vector3.new(0, 48, 0),
		Vector3.new(7, 44, 6),
		Vector3.new(-7, 45, 5),
		Vector3.new(0, 46, -7),
	}
	for i, pos in glowNodes do
		local glow = makePart(model, {
			Name = "GlowingBlossomOrb_" .. i,
			Size = Vector3.new(4, 4, 4),
			CFrame = baseCF * CFrame.new(pos),
			BrickColor = colors.NeonElement,
			Material = Enum.Material.Neon,
			Transparency = 0.2,
			CanCollide = false,
			CanTouch = false,
			CanQuery = false,
			CastShadow = false,
		})
		makePointLight(glow, Color3.fromRGB(255, 185, 220), 2.8, 38)
	end

	-- Falling Petal Emitter
	local emitterPart = makePart(model, {
		Name = "PetalEmitterNode",
		Size = Vector3.new(12, 2, 12),
		CFrame = baseCF * CFrame.new(0, 52, 0),
		Transparency = 1,
		CanCollide = false,
		CanTouch = false,
		CanQuery = false,
		CastShadow = false,
	})
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "BlossomPetalEmitter"
	emitter.Color = ColorSequence.new(Color3.fromRGB(255, 185, 205), Color3.fromRGB(255, 220, 235))
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.8),
		NumberSequenceKeypoint.new(1, 0.4),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(0.8, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Lifetime = NumberRange.new(5, 9)
	emitter.Rate = 12
	emitter.Speed = NumberRange.new(2, 6)
	emitter.SpreadAngle = Vector2.new(35, 35)
	emitter.VelocitySpread = 35
	emitter.EmissionDirection = Enum.NormalId.Bottom
	emitter.Parent = emitterPart

	-- Phase 2.3: stretch the trunk/canopy span so the crest lands on the requested summit height
	applyVerticalScale(model, baseCF, targetHeight, BLOSSOM_DEFAULT_HEIGHT)

	return model
end

--------------------------------------------------------------------------------
-- 3. Twin Pierced Sea Arches (Y: 48)
-- Massive natural rock arches with clear sail-through clearance for boats.
-- Walkable stepped cliff path leading to scenic summit bridge path; turquoise glow.
-- Phase 2.3: `options.height` scales the arch span so the summit crest lands on the
-- Whispering Cove ceiling (Y: 68); nil keeps the legacy Y: 49 span (arches stay
-- sail-through: their clearance grows proportionally with height).
--------------------------------------------------------------------------------

function LandmarkKit.createSeaArches(
	cframe: CFrame?,
	palette: (Palette | BrickColorPalette)?,
	options: LandmarkOptions?
): Model
	local baseCF = cframe or CFrame.new()
	local colors = resolveBrickColors(palette, "WhisperingCove")
	local targetHeight = (options and options.height) or GROTTO_ARCHES_DEFAULT_HEIGHT

	local model = Instance.new("Model")
	model.Name = "TwinPiercedSeaArches"

	-- Root Part
	local root = makePart(model, {
		Name = "RootPart",
		Size = Vector3.new(96, 2, 48),
		CFrame = baseCF * CFrame.new(0, 1, 0),
		BrickColor = colors.Ground,
	})
	model.PrimaryPart = root

	-- 3 Massive Rock Piers rising from the water
	-- Pier West (has walkable stepped path)
	makePart(model, {
		Name = "WestPierBase",
		Size = Vector3.new(18, 16, 28),
		CFrame = baseCF * CFrame.new(-34, 8, 0),
		BrickColor = colors.PathRockTrim,
	})
	makePart(model, {
		Name = "WestPierShaft",
		Size = Vector3.new(16, 18, 24),
		CFrame = baseCF * CFrame.new(-34, 25, 0),
		BrickColor = colors.PathRockTrim,
	})

	-- Pier Center (central keystone pier)
	makePart(model, {
		Name = "CenterPierBase",
		Size = Vector3.new(18, 18, 30),
		CFrame = baseCF * CFrame.new(2, 9, 0),
		BrickColor = colors.PathRockTrim,
	})
	makePart(model, {
		Name = "CenterPierShaft",
		Size = Vector3.new(16, 20, 26),
		CFrame = baseCF * CFrame.new(2, 27, 0),
		BrickColor = colors.PathRockTrim,
	})

	-- Pier East
	makePart(model, {
		Name = "EastPierBase",
		Size = Vector3.new(16, 14, 26),
		CFrame = baseCF * CFrame.new(36, 7, 0),
		BrickColor = colors.PathRockTrim,
	})
	makePart(model, {
		Name = "EastPierShaft",
		Size = Vector3.new(14, 18, 22),
		CFrame = baseCF * CFrame.new(36, 23, 0),
		BrickColor = colors.PathRockTrim,
	})

	-- Sail-Through Arch 1 (West to Center):
	-- Clearance: 24 studs wide, 24 studs high from sea level. Boats can glide straight through!
	makePart(model, {
		Name = "Arch1Lintel",
		Size = Vector3.new(24, 7, 18),
		CFrame = baseCF * CFrame.new(-16, 32.5, 0),
		BrickColor = colors.PathRockTrim,
	})
	makeWedge(model, {
		Name = "Arch1SpringWest",
		Size = Vector3.new(18, 8, 7),
		CFrame = baseCF * CFrame.new(-24, 25, 0) * CFrame.Angles(0, math.rad(-90), 0),
		BrickColor = colors.PathRockTrim,
	})
	makeWedge(model, {
		Name = "Arch1SpringCenter",
		Size = Vector3.new(18, 8, 7),
		CFrame = baseCF * CFrame.new(-8, 25, 0) * CFrame.Angles(0, math.rad(90), 0),
		BrickColor = colors.PathRockTrim,
	})

	-- Sail-Through Arch 2 (Center to East):
	-- Clearance: 20 studs wide, 20 studs high from sea level.
	makePart(model, {
		Name = "Arch2Lintel",
		Size = Vector3.new(20, 6, 16),
		CFrame = baseCF * CFrame.new(20, 30, 0),
		BrickColor = colors.PathRockTrim,
	})
	makeWedge(model, {
		Name = "Arch2SpringCenter",
		Size = Vector3.new(16, 7, 6),
		CFrame = baseCF * CFrame.new(12, 23.5, 0) * CFrame.Angles(0, math.rad(-90), 0),
		BrickColor = colors.PathRockTrim,
	})
	makeWedge(model, {
		Name = "Arch2SpringEast",
		Size = Vector3.new(16, 7, 6),
		CFrame = baseCF * CFrame.new(28, 23.5, 0) * CFrame.Angles(0, math.rad(90), 0),
		BrickColor = colors.PathRockTrim,
	})

	-- Walkable Stepped Cliff Path ascending the West Pier from sea level to summit
	local stepOffsets = {
		Vector3.new(-44, 3, 10),
		Vector3.new(-43, 7, 5),
		Vector3.new(-42, 11, 0),
		Vector3.new(-41, 15, -6),
		Vector3.new(-38, 19, -12),
		Vector3.new(-34, 23, -12),
		Vector3.new(-30, 27, -8),
		Vector3.new(-32, 31, -2),
		Vector3.new(-34, 35, 0),
	}
	for i, pos in stepOffsets do
		makePart(model, {
			Name = "ArchPathStep_" .. i,
			Size = Vector3.new(6, 1.4, 7),
			CFrame = baseCF * CFrame.new(pos),
			BrickColor = colors.PathRockTrim,
			TopSurface = Enum.SurfaceType.Studs,
		})
	end

	-- Summit Walkable Natural Bridge (Across both arches from X: -34 to X: 36)
	makePart(model, {
		Name = "SummitBridgeWest",
		Size = Vector3.new(24, 2, 8),
		CFrame = baseCF * CFrame.new(-16, 36.5, 0),
		BrickColor = colors.PathRockTrim,
		TopSurface = Enum.SurfaceType.Studs,
	})
	makePart(model, {
		Name = "SummitBridgeEast",
		Size = Vector3.new(22, 2, 8),
		CFrame = baseCF * CFrame.new(19, 34, 0),
		BrickColor = colors.PathRockTrim,
		TopSurface = Enum.SurfaceType.Studs,
	})

	-- Safety Parapet Boulders along the bridge edges
	local parapetOffsets = {
		Vector3.new(-24, 38, 4.5),
		Vector3.new(-12, 38, 4.5),
		Vector3.new(0, 38, 4.5),
		Vector3.new(14, 36, 4.5),
		Vector3.new(-24, 38, -4.5),
		Vector3.new(-12, 38, -4.5),
		Vector3.new(0, 38, -4.5),
		Vector3.new(14, 36, -4.5),
	}
	for i, p in parapetOffsets do
		makePart(model, {
			Name = "BridgeParapet_" .. i,
			Size = Vector3.new(4, 2.5, 2),
			CFrame = baseCF * CFrame.new(p),
			BrickColor = colors.PathRockTrim,
		})
	end

	-- Summit Overlook Pinnacle reaching Y: 48
	makePart(model, {
		Name = "SummitCenterPinnacle",
		Size = Vector3.new(10, 8, 12),
		CFrame = baseCF * CFrame.new(2, 41, 0),
		BrickColor = colors.PathRockTrim,
	})
	makePart(model, {
		Name = "SummitSpireCrest",
		Size = Vector3.new(4, 6, 4),
		CFrame = baseCF * CFrame.new(2, 46, 0),
		BrickColor = colors.PathRockTrim,
	})

	-- Glowing Sea Crystals & Ethereal Turquoise Lights
	local crystalPositions = {
		Vector3.new(-16, 26, 0),
		Vector3.new(20, 24, 0),
		Vector3.new(2, 44, 2),
		Vector3.new(-34, 37, 2),
	}
	for i, cpos in crystalPositions do
		local crystal = makePart(model, {
			Name = "SeaCrystal_" .. i,
			Size = Vector3.new(2, 3.5, 2),
			CFrame = baseCF * CFrame.new(cpos) * CFrame.Angles(math.rad(15), math.rad(30), 0),
			BrickColor = colors.NeonElement,
			Material = Enum.Material.Neon,
			CanCollide = false,
			CanTouch = false,
			CanQuery = false,
			CastShadow = false,
		})
		makePointLight(crystal, Color3.fromRGB(0, 240, 230), 2.5, 36)
	end

	-- Phase 2.3: stretch the arch/piers span so the summit crest lands on the requested height
	applyVerticalScale(model, baseCF, targetHeight, GROTTO_ARCHES_DEFAULT_HEIGHT)

	return model
end

--------------------------------------------------------------------------------
-- 4. Smuggler's Watchtower (Y: 44)
-- Timber stilt frame with cross braces, climbable ladders, lower/upper decks,
-- overhanging hip roof, and red beacon lantern.
--------------------------------------------------------------------------------

-- Phase 2.3: `options.height` (studs above the base CFrame) scales the stilt frame so
-- the roof finial lands on the Smuggler's Atoll ceiling (Y: 26); nil keeps legacy Y: 45.5.
-- Note: decks/ladders scale proportionally, so multi-deck climbability is preserved.
function LandmarkKit.createWatchtower(
	cframe: CFrame?,
	palette: (Palette | BrickColorPalette)?,
	options: LandmarkOptions?
): Model
	local baseCF = cframe or CFrame.new()
	local colors = resolveBrickColors(palette, "SmugglersAtoll")
	local targetHeight = (options and options.height) or WATCHTOWER_DEFAULT_HEIGHT

	local model = Instance.new("Model")
	model.Name = "SmugglersWatchtower"

	-- Root Part
	local root = makePart(model, {
		Name = "RootPart",
		Size = Vector3.new(24, 2, 24),
		CFrame = baseCF * CFrame.new(0, 1, 0),
		BrickColor = colors.Ground,
	})
	model.PrimaryPart = root

	-- 4 Main Timber Stilt Posts (Splayed outward for stability)
	local legPositions = {
		{ Vector3.new(-6.5, 17, -6.5), CFrame.Angles(math.rad(-3), 0, math.rad(3)) },
		{ Vector3.new(6.5, 17, -6.5), CFrame.Angles(math.rad(-3), 0, math.rad(-3)) },
		{ Vector3.new(-6.5, 17, 6.5), CFrame.Angles(math.rad(3), 0, math.rad(3)) },
		{ Vector3.new(6.5, 17, 6.5), CFrame.Angles(math.rad(3), 0, math.rad(-3)) },
	}
	for i, leg in legPositions do
		makePart(model, {
			Name = "StiltPost_" .. i,
			Size = Vector3.new(2, 34, 2),
			CFrame = baseCF * CFrame.new(leg[1]) * leg[2],
			BrickColor = colors.StructuresWood,
		})
	end

	-- Structural Cross-Brace Ties (Lower tier at Y: 10)
	local braceLower = {
		{ Vector3.new(0, 10, -6.5), Vector3.new(14, 1.5, 1.5) },
		{ Vector3.new(0, 10, 6.5), Vector3.new(14, 1.5, 1.5) },
		{ Vector3.new(-6.5, 10, 0), Vector3.new(1.5, 1.5, 14) },
		{ Vector3.new(6.5, 10, 0), Vector3.new(1.5, 1.5, 14) },
	}
	for i, b in braceLower do
		makePart(model, {
			Name = "BraceLower_" .. i,
			Size = b[2],
			CFrame = baseCF * CFrame.new(b[1]),
			BrickColor = colors.StructuresWood,
		})
	end

	-- Lower Deck / Landing at Y: 16 (Studs surface)
	makePart(model, {
		Name = "LowerDeckFloor",
		Size = Vector3.new(12, 1.5, 12),
		CFrame = baseCF * CFrame.new(0, 16, 0),
		BrickColor = colors.StructuresWood,
		TopSurface = Enum.SurfaceType.Studs,
	})

	-- Upper Lookout Observation Deck at Y: 32
	makePart(model, {
		Name = "UpperDeckFloor",
		Size = Vector3.new(17, 1.5, 17),
		CFrame = baseCF * CFrame.new(0, 32, 0),
		BrickColor = colors.StructuresWood,
		TopSurface = Enum.SurfaceType.Studs,
	})

	-- Upper Deck Guardrails
	local railConfigs = {
		{ Vector3.new(0, 34.5, 8), Vector3.new(17, 3, 1) },
		{ Vector3.new(0, 34.5, -8), Vector3.new(17, 3, 1) },
		{ Vector3.new(8, 34.5, 0), Vector3.new(1, 3, 17) },
		{ Vector3.new(-8, 34.5, 0), Vector3.new(1, 3, 17) },
	}
	for i, rc in railConfigs do
		makePart(model, {
			Name = "DeckRailing_" .. i,
			Size = rc[2],
			CFrame = baseCF * CFrame.new(rc[1]),
			BrickColor = colors.StructuresWood,
		})
	end

	-- Climbable Ladders (Ground -> Lower Deck, Lower Deck -> Upper Deck)
	makeTruss(model, {
		Name = "LadderLower",
		Size = Vector3.new(2, 16, 2),
		CFrame = baseCF * CFrame.new(4, 8, -6),
		BrickColor = colors.PathRockTrim,
	})
	makeTruss(model, {
		Name = "LadderUpper",
		Size = Vector3.new(2, 16, 2),
		CFrame = baseCF * CFrame.new(-4, 24, 5.5),
		BrickColor = colors.PathRockTrim,
	})

	-- 4 Roof Canopy Support Posts
	local roofPosts = {
		Vector3.new(-6.5, 36, -6.5),
		Vector3.new(6.5, 36, -6.5),
		Vector3.new(-6.5, 36, 6.5),
		Vector3.new(6.5, 36, 6.5),
	}
	for i, rpos in roofPosts do
		makePart(model, {
			Name = "RoofPost_" .. i,
			Size = Vector3.new(1.5, 7, 1.5),
			CFrame = baseCF * CFrame.new(rpos),
			BrickColor = colors.StructuresWood,
		})
	end

	-- Overhanging Pitched Hip Roof (Y: 39 to Y: 44)
	makePart(model, {
		Name = "RoofBasePlank",
		Size = Vector3.new(19, 1.5, 19),
		CFrame = baseCF * CFrame.new(0, 39.5, 0),
		BrickColor = colors.PathRockTrim,
	})
	makePart(model, {
		Name = "RoofMiddleTier",
		Size = Vector3.new(14, 2, 14),
		CFrame = baseCF * CFrame.new(0, 41, 0),
		BrickColor = colors.StructuresWood,
	})
	makePart(model, {
		Name = "RoofRidgeCap",
		Size = Vector3.new(7, 2, 7),
		CFrame = baseCF * CFrame.new(0, 42.5, 0),
		BrickColor = colors.StructuresWood,
	})
	makePart(model, {
		Name = "RoofFinialSpire",
		Size = Vector3.new(1, 3, 1),
		CFrame = baseCF * CFrame.new(0, 44, 0),
		BrickColor = colors.InteractableAccent,
	})

	-- Crane Boom & Hanging Red Beacon Lantern
	makePart(model, {
		Name = "LanternCraneArm",
		Size = Vector3.new(1, 1, 5),
		CFrame = baseCF * CFrame.new(0, 35, 9.5),
		BrickColor = colors.StructuresWood,
	})
	local lanternCore = makePart(model, {
		Name = "RedBeaconLantern",
		Size = Vector3.new(2.5, 3, 2.5),
		CFrame = baseCF * CFrame.new(0, 33, 12),
		BrickColor = colors.NeonElement,
		Material = Enum.Material.Neon,
		CanCollide = false,
		CanTouch = false,
		CanQuery = false,
		CastShadow = false,
	})
	makePointLight(lanternCore, Color3.fromRGB(255, 35, 20), 4, 48)

	-- Phase 2.3: stretch the stilt/deck span so the finial lands on the requested height
	applyVerticalScale(model, baseCF, targetHeight, WATCHTOWER_DEFAULT_HEIGHT)

	return model
end

--------------------------------------------------------------------------------
-- 5. Galleon Shipwreck Mast (Y: 68)
-- Tilted main mast rising from shattered hull ribs; climbable ratlines to crow's nest;
-- yardarms, tattered sail remnants, and bleached lookout perch.
--------------------------------------------------------------------------------

-- Phase 2.3: `options.height` (studs above the base CFrame) scales the tilted mast so
-- the pennant masthead lands on the Desert ceiling (Y: 62); nil keeps the legacy Y: 68 span.
function LandmarkKit.createShipwreckMast(
	cframe: CFrame?,
	palette: (Palette | BrickColorPalette)?,
	options: LandmarkOptions?
): Model
	local baseCF = cframe or CFrame.new()
	local colors = resolveBrickColors(palette, "DesertShoals")
	local targetHeight = (options and options.height) or SHIPWRECK_DEFAULT_HEIGHT

	local model = Instance.new("Model")
	model.Name = "GalleonShipwreckMast"

	-- Root Part
	local root = makePart(model, {
		Name = "RootPart",
		Size = Vector3.new(36, 2, 36),
		CFrame = baseCF * CFrame.new(0, 1, 0),
		BrickColor = colors.Ground,
	})
	model.PrimaryPart = root

	-- Sunken Keel & Hull Timber Plinth (Tilted 15 degrees)
	makePart(model, {
		Name = "KeelSpine",
		Size = Vector3.new(6, 6, 32),
		CFrame = baseCF * CFrame.new(0, 3, 0) * CFrame.Angles(0, math.rad(20), math.rad(12)),
		BrickColor = colors.StructuresWood,
	})

	-- Shattered Curved Hull Rib Frames jutting out of the sand
	local ribConfigs = {
		{ Vector3.new(-8, 6, -10), CFrame.Angles(math.rad(20), 0, math.rad(-25)) },
		{ Vector3.new(-9, 7, 0), CFrame.Angles(math.rad(10), 0, math.rad(-30)) },
		{ Vector3.new(-8, 6, 10), CFrame.Angles(math.rad(-15), 0, math.rad(-22)) },
		{ Vector3.new(8, 5, -8), CFrame.Angles(math.rad(15), 0, math.rad(20)) },
		{ Vector3.new(8, 6, 8), CFrame.Angles(math.rad(-10), 0, math.rad(24)) },
	}
	for i, rcfg in ribConfigs do
		makePart(model, {
			Name = "HullRib_" .. i,
			Size = Vector3.new(2, 14, 2),
			CFrame = baseCF * CFrame.new(rcfg[1]) * rcfg[2],
			BrickColor = colors.StructuresWood,
		})
	end

	-- Broken Deck Planks around the mast step (Walkable staging deck)
	makePart(model, {
		Name = "BrokenDeckPlank1",
		Size = Vector3.new(8, 1.2, 16),
		CFrame = baseCF * CFrame.new(-2, 4, 0) * CFrame.Angles(math.rad(5), math.rad(18), math.rad(10)),
		BrickColor = colors.StructuresWood,
		TopSurface = Enum.SurfaceType.Studs,
	})

	-- Massive Tilted Main Mast (Angled ~16° pitch and 6° roll)
	local mastAngle = CFrame.Angles(math.rad(14), math.rad(10), math.rad(-6))

	-- Lower Mast Section (Y: 5 to Y: 35)
	makePart(model, {
		Name = "LowerMast",
		Size = Vector3.new(3.5, 34, 3.5),
		CFrame = baseCF * CFrame.new(-1, 18, -2) * mastAngle,
		BrickColor = colors.StructuresWood,
	})

	-- Trestletrees Mid-Platform at Y: 32
	makePart(model, {
		Name = "TrestletreesPlatform",
		Size = Vector3.new(7, 1.5, 7),
		CFrame = baseCF * CFrame.new(-2.5, 32, -5.5) * mastAngle,
		BrickColor = colors.StructuresWood,
		TopSurface = Enum.SurfaceType.Studs,
	})

	-- Topmast continuing the tilt up to Y: 68
	makePart(model, {
		Name = "Topmast",
		Size = Vector3.new(2.5, 34, 2.5),
		CFrame = baseCF * CFrame.new(-4.5, 48, -9) * mastAngle,
		BrickColor = colors.StructuresWood,
	})

	-- Lower Yardarm (Crossbar at Y: 28)
	makePart(model, {
		Name = "LowerYardarm",
		Size = Vector3.new(26, 1.5, 1.5),
		CFrame = baseCF * CFrame.new(-2, 28, -4.5) * mastAngle * CFrame.Angles(0, math.rad(80), 0),
		BrickColor = colors.StructuresWood,
	})

	-- Upper Yardarm (Crossbar at Y: 46)
	makePart(model, {
		Name = "UpperYardarm",
		Size = Vector3.new(18, 1.2, 1.2),
		CFrame = baseCF * CFrame.new(-4, 46, -8.5) * mastAngle * CFrame.Angles(0, math.rad(80), 0),
		BrickColor = colors.StructuresWood,
	})

	-- Tattered Bleached Sail Canvases
	makePart(model, {
		Name = "TatteredSailCanvas1",
		Size = Vector3.new(16, 8, 0.4),
		CFrame = baseCF * CFrame.new(-2, 24, -4.5) * mastAngle * CFrame.Angles(0, math.rad(80), 0),
		BrickColor = colors.PathRockTrim,
		Transparency = 0.25,
		CanCollide = false,
		CanTouch = false,
		CanQuery = false,
		CastShadow = false,
	})

	-- Climbable Ratlines (TrussParts running up the tilted mast to crow's nest)
	makeTruss(model, {
		Name = "RatlinesLower",
		Size = Vector3.new(2, 28, 2),
		CFrame = baseCF * CFrame.new(2, 16, 2) * mastAngle,
		BrickColor = colors.PathRockTrim,
	})
	makeTruss(model, {
		Name = "RatlinesUpper",
		Size = Vector3.new(2, 24, 2),
		CFrame = baseCF * CFrame.new(-0.5, 40, -3.5) * mastAngle,
		BrickColor = colors.PathRockTrim,
	})

	-- Crow's Nest Lookout Barrel at Y: 54
	local crowsNestCF = baseCF * CFrame.new(-5, 54, -10.5) * mastAngle
	makePart(model, {
		Name = "CrowsNestFloor",
		Size = Vector3.new(8, 1.5, 8),
		CFrame = crowsNestCF,
		BrickColor = colors.StructuresWood,
		TopSurface = Enum.SurfaceType.Studs,
	})

	-- Crow's Nest Enclosing Rim (Walkable lookout interior)
	local nestRimOffsets = {
		{ Vector3.new(0, 2, 3.5), Vector3.new(8, 3.5, 1) },
		{ Vector3.new(0, 2, -3.5), Vector3.new(8, 3.5, 1) },
		{ Vector3.new(3.5, 2, 0), Vector3.new(1, 3.5, 8) },
		{ Vector3.new(-3.5, 2, 0), Vector3.new(1, 3.5, 8) },
	}
	for i, nro in nestRimOffsets do
		makePart(model, {
			Name = "NestRim_" .. i,
			Size = nro[2],
			CFrame = crowsNestCF * CFrame.new(nro[1]),
			BrickColor = colors.StructuresWood,
		})
	end

	-- Masthead Cap & Pirate Pennant reaching Y: 68
	makePart(model, {
		Name = "MastheadCap",
		Size = Vector3.new(2, 4, 2),
		CFrame = baseCF * CFrame.new(-6.5, 65, -13) * mastAngle,
		BrickColor = colors.InteractableAccent,
	})
	makePart(model, {
		Name = "PiratePennantFlag",
		Size = Vector3.new(1, 3, 6),
		CFrame = baseCF * CFrame.new(-6.5, 66, -16) * mastAngle,
		BrickColor = colors.NeonElement,
		CanCollide = false,
		CanTouch = false,
		CanQuery = false,
		CastShadow = false,
	})

	-- Signal Lantern suspended beneath crow's nest
	local wreckLantern = makePart(model, {
		Name = "WreckSignalLantern",
		Size = Vector3.new(2, 2.5, 2),
		CFrame = crowsNestCF * CFrame.new(0, -2.5, 0),
		BrickColor = colors.NeonElement,
		Material = Enum.Material.Neon,
		CanCollide = false,
		CanTouch = false,
		CanQuery = false,
		CastShadow = false,
	})
	makePointLight(wreckLantern, Color3.fromRGB(255, 150, 40), 3, 40)

	-- Phase 2.3: stretch the mast span so the pennant lands on the requested summit height
	applyVerticalScale(model, baseCF, targetHeight, SHIPWRECK_DEFAULT_HEIGHT)

	return model
end

--------------------------------------------------------------------------------
-- 6. Overgrown Stone Ruin Spire (Y: 85)
-- Square step pyramid with walkable stepped terraces, monumental front staircase
-- leading to peak altar, carved megalith pillars, and glowing ancient rune.
--------------------------------------------------------------------------------

-- Phase 2.3: `options.height` (studs above the base CFrame) scales the step pyramid so
-- the monolith top lands on the Jungle ceiling (Y: 88); nil keeps the legacy Y: 85 span.
-- Terraces, the monumental staircase, and megalith climb all scale proportionally.
function LandmarkKit.createRuinSpire(
	cframe: CFrame?,
	palette: (Palette | BrickColorPalette)?,
	options: LandmarkOptions?
): Model
	local baseCF = cframe or CFrame.new()
	local colors = resolveBrickColors(palette, "JungleRuins")
	local targetHeight = (options and options.height) or PYRAMID_DEFAULT_HEIGHT

	local model = Instance.new("Model")
	model.Name = "OvergrownStoneRuinSpire"

	-- Root Part
	local root = makePart(model, {
		Name = "RootPart",
		Size = Vector3.new(64, 2, 64),
		CFrame = baseCF * CFrame.new(0, 1, 0),
		BrickColor = colors.Ground,
	})
	model.PrimaryPart = root

	-- 4 Monumental Stepped Pyramid Terraces
	-- Tier 1 Base (Y: 2 to 12)
	makePart(model, {
		Name = "PyramidTier1",
		Size = Vector3.new(56, 10, 56),
		CFrame = baseCF * CFrame.new(0, 7, 0),
		BrickColor = colors.PathRockTrim,
		TopSurface = Enum.SurfaceType.Studs,
	})
	-- Tier 2 (Y: 12 to 22)
	makePart(model, {
		Name = "PyramidTier2",
		Size = Vector3.new(44, 10, 44),
		CFrame = baseCF * CFrame.new(0, 17, 0),
		BrickColor = colors.PathRockTrim,
		TopSurface = Enum.SurfaceType.Studs,
	})
	-- Tier 3 (Y: 22 to 32)
	makePart(model, {
		Name = "PyramidTier3",
		Size = Vector3.new(32, 10, 32),
		CFrame = baseCF * CFrame.new(0, 27, 0),
		BrickColor = colors.PathRockTrim,
		TopSurface = Enum.SurfaceType.Studs,
	})
	-- Tier 4 (Y: 32 to 42)
	makePart(model, {
		Name = "PyramidTier4",
		Size = Vector3.new(22, 10, 22),
		CFrame = baseCF * CFrame.new(0, 37, 0),
		BrickColor = colors.PathRockTrim,
		TopSurface = Enum.SurfaceType.Studs,
	})

	-- Grand Central Monumental Staircase (Walkable from ground Y: 2 up to Tier 4 Y: 42)
	-- 24 stepped treads with rise = 1.6 studs so humanoid can walk continuously
	for step = 1, 22 do
		local y = 2 + (step * 1.8)
		local z = 29 - (step * 1.15)
		makePart(model, {
			Name = "PyramidStairStep_" .. step,
			Size = Vector3.new(8, 1.4, 3),
			CFrame = baseCF * CFrame.new(0, y, z),
			BrickColor = colors.PathRockTrim,
			TopSurface = Enum.SurfaceType.Studs,
		})
	end

	-- Summit Sanctuary Altar Platform at Y: 43
	makePart(model, {
		Name = "SummitAltarPlinth",
		Size = Vector3.new(16, 2, 16),
		CFrame = baseCF * CFrame.new(0, 43, 0),
		BrickColor = colors.PathRockTrim,
		TopSurface = Enum.SurfaceType.Studs,
	})

	-- 4 Carved Megalithic Ruin Pillars
	local pillarPositions = {
		Vector3.new(-6, 54, -6),
		Vector3.new(6, 54, -6),
		Vector3.new(-6, 54, 6),
		Vector3.new(6, 54, 6),
	}
	for i, pos in pillarPositions do
		makePart(model, {
			Name = "MegalithPillar_" .. i,
			Size = Vector3.new(3, 20, 3),
			CFrame = baseCF * CFrame.new(pos),
			BrickColor = colors.PathRockTrim,
		})
	end

	-- Lintel Beams atop Megaliths (Y: 64)
	makePart(model, {
		Name = "MegalithLintelNorth",
		Size = Vector3.new(15, 2.5, 3),
		CFrame = baseCF * CFrame.new(0, 64.5, -6),
		BrickColor = colors.PathRockTrim,
	})
	makePart(model, {
		Name = "MegalithLintelSouth",
		Size = Vector3.new(15, 2.5, 3),
		CFrame = baseCF * CFrame.new(0, 64.5, 6),
		BrickColor = colors.PathRockTrim,
	})
	makePart(model, {
		Name = "MegalithLintelWest",
		Size = Vector3.new(3, 2.5, 15),
		CFrame = baseCF * CFrame.new(-6, 64.5, 0),
		BrickColor = colors.PathRockTrim,
	})
	makePart(model, {
		Name = "MegalithLintelEast",
		Size = Vector3.new(3, 2.5, 15),
		CFrame = baseCF * CFrame.new(6, 64.5, 0),
		BrickColor = colors.PathRockTrim,
	})

	-- Soaring Ruin Spire Monolith reaching Y: 85
	makePart(model, {
		Name = "RuinSpireMonolithLower",
		Size = Vector3.new(6, 12, 6),
		CFrame = baseCF * CFrame.new(0, 71, 0),
		BrickColor = colors.PathRockTrim,
	})
	makePart(model, {
		Name = "RuinSpireMonolithUpper",
		Size = Vector3.new(4, 10, 4),
		CFrame = baseCF * CFrame.new(0, 80, 0),
		BrickColor = colors.PathRockTrim,
	})

	-- Ancient Stone Altar Table & Glowing Relic
	makePart(model, {
		Name = "AltarTable",
		Size = Vector3.new(6, 3, 4),
		CFrame = baseCF * CFrame.new(0, 45.5, 0),
		BrickColor = colors.StructuresWood,
	})
	local glowingRelic = makePart(model, {
		Name = "GlowingAncientRune",
		Size = Vector3.new(2, 2.5, 2),
		CFrame = baseCF * CFrame.new(0, 48.5, 0),
		BrickColor = colors.NeonElement,
		Material = Enum.Material.Neon,
		CanCollide = false,
		CanTouch = false,
		CanQuery = false,
		CastShadow = false,
	})
	makePointLight(glowingRelic, Color3.fromRGB(40, 255, 60), 3.5, 42)

	-- Overgrown Ivy Vines (Decorative foliage draping down terrace walls)
	local vineConfigs = {
		{ Vector3.new(-18, 14, 28), Vector3.new(4, 16, 1) },
		{ Vector3.new(18, 14, 28), Vector3.new(4, 16, 1) },
		{ Vector3.new(-28, 14, 0), Vector3.new(1, 16, 6) },
		{ Vector3.new(28, 14, 0), Vector3.new(1, 16, 6) },
	}
	for i, v in vineConfigs do
		makePart(model, {
			Name = "OvergrownVine_" .. i,
			Size = v[2],
			CFrame = baseCF * CFrame.new(v[1]),
			BrickColor = colors.Foliage,
			CanCollide = false,
			CanTouch = false,
			CanQuery = false,
			CastShadow = false,
		})
	end

	-- Phase 2.3: stretch the pyramid span so the monolith lands on the requested summit height
	applyVerticalScale(model, baseCF, targetHeight, PYRAMID_DEFAULT_HEIGHT)

	return model
end

--------------------------------------------------------------------------------
-- 7. Skull Rock & Fort Cannon Battery (Y: 64)
-- Craggy basalt skull formation with mouth cavern gate, interior staircase up to
-- fort cannon battery platform, 3 coastal defense cannons, and flaming braziers.
--------------------------------------------------------------------------------

-- Phase 2.3: `options.height` (studs above the base CFrame) scales the bastion so the
-- skull crest lands on the Pirate Fort ceiling (Y: 78); nil keeps the legacy Y: 66 span.
-- The battery deck/cannons stay at knee height (scaled proportionally) for gameplay.
function LandmarkKit.createSkullBastion(
	cframe: CFrame?,
	palette: (Palette | BrickColorPalette)?,
	options: LandmarkOptions?
): Model
	local baseCF = cframe or CFrame.new()
	local colors = resolveBrickColors(palette, "PirateFort")
	local targetHeight = (options and options.height) or SKULL_BASTION_DEFAULT_HEIGHT

	local model = Instance.new("Model")
	model.Name = "SkullRockCannonBastion"

	-- Root Part
	local root = makePart(model, {
		Name = "RootPart",
		Size = Vector3.new(56, 2, 52),
		CFrame = baseCF * CFrame.new(0, 1, 0),
		BrickColor = colors.Ground,
	})
	model.PrimaryPart = root

	-- Craggy Basalt Skull Lower Jaw & Mouth Gate (Walkable arched portal)
	makePart(model, {
		Name = "JawFoundationLeft",
		Size = Vector3.new(14, 12, 18),
		CFrame = baseCF * CFrame.new(-16, 7, 12),
		BrickColor = colors.PathRockTrim,
	})
	makePart(model, {
		Name = "JawFoundationRight",
		Size = Vector3.new(14, 12, 18),
		CFrame = baseCF * CFrame.new(16, 7, 12),
		BrickColor = colors.PathRockTrim,
	})

	-- Jagged Basalt Tooth Pillars flanking the mouth tunnel
	local teethOffsets = {
		Vector3.new(-8, 5, 20),
		Vector3.new(-5, 6, 20),
		Vector3.new(5, 6, 20),
		Vector3.new(8, 5, 20),
	}
	for i, tp in teethOffsets do
		makePart(model, {
			Name = "SkullTooth_" .. i,
			Size = Vector3.new(2, 6, 2),
			CFrame = baseCF * CFrame.new(tp),
			BrickColor = colors.PathRockTrim,
		})
	end

	-- Skull Mouth Tunnel Lintel (Upper jaw at Y: 14)
	makePart(model, {
		Name = "UpperJawLintel",
		Size = Vector3.new(24, 4, 16),
		CFrame = baseCF * CFrame.new(0, 14, 12),
		BrickColor = colors.PathRockTrim,
	})

	-- Mid-Skull Cranium & Deep Shadowed Eye Sockets
	makePart(model, {
		Name = "SkullCheekLeft",
		Size = Vector3.new(10, 18, 20),
		CFrame = baseCF * CFrame.new(-18, 24, 10),
		BrickColor = colors.PathRockTrim,
	})
	makePart(model, {
		Name = "SkullCheekRight",
		Size = Vector3.new(10, 18, 20),
		CFrame = baseCF * CFrame.new(18, 24, 10),
		BrickColor = colors.PathRockTrim,
	})
	makePart(model, {
		Name = "NasalBridgeCentral",
		Size = Vector3.new(6, 16, 16),
		CFrame = baseCF * CFrame.new(0, 24, 11),
		BrickColor = colors.PathRockTrim,
	})

	-- Deep Shadowed Recessed Eye Sockets (Really black)
	makePart(model, {
		Name = "EyeSocketLeft",
		Size = Vector3.new(6, 7, 6),
		CFrame = baseCF * CFrame.new(-9, 26, 17),
		BrickColor = colors.Ground,
	})
	makePart(model, {
		Name = "EyeSocketRight",
		Size = Vector3.new(6, 7, 6),
		CFrame = baseCF * CFrame.new(9, 26, 17),
		BrickColor = colors.Ground,
	})

	-- Heavy Arched Brow Ridge (Y: 33)
	makePart(model, {
		Name = "BrowRidge",
		Size = Vector3.new(38, 5, 14),
		CFrame = baseCF * CFrame.new(0, 33.5, 12),
		BrickColor = colors.PathRockTrim,
	})

	-- Walkable Interior Skull Tunnel Stairs leading to Battery Platform
	for step = 1, 10 do
		local y = 3 + (step * 3.8)
		local z = 6 - (step * 2.2)
		makePart(model, {
			Name = "SkullTunnelStep_" .. step,
			Size = Vector3.new(7, 1.4, 4),
			CFrame = baseCF * CFrame.new(0, y, z),
			BrickColor = colors.StructuresWood,
			TopSurface = Enum.SurfaceType.Studs,
		})
	end

	-- Fort Cannon Battery Platform at Y: 43 (Studs surface)
	makePart(model, {
		Name = "CannonBatteryDeck",
		Size = Vector3.new(36, 2, 26),
		CFrame = baseCF * CFrame.new(0, 43, -2),
		BrickColor = colors.StructuresWood,
		TopSurface = Enum.SurfaceType.Studs,
	})

	-- Fort Battlements / Crenellated Parapet Walls
	local parapetWalls = {
		{ Vector3.new(0, 46, 10), Vector3.new(36, 4, 2) },
		{ Vector3.new(-17, 46, -2), Vector3.new(2, 4, 26) },
		{ Vector3.new(17, 46, -2), Vector3.new(2, 4, 26) },
	}
	for i, pw in parapetWalls do
		makePart(model, {
			Name = "BatteryParapet_" .. i,
			Size = pw[2],
			CFrame = baseCF * CFrame.new(pw[1]),
			BrickColor = colors.PathRockTrim,
		})
	end

	-- 3 Coastal Defense Cannons
	local cannonX = { -10, 0, 10 }
	for i, cx in cannonX do
		-- Cannon Wooden Carriage
		makePart(model, {
			Name = "CannonCarriage_" .. i,
			Size = Vector3.new(4, 2.5, 6),
			CFrame = baseCF * CFrame.new(cx, 45.5, 6),
			BrickColor = colors.StructuresWood,
		})
		-- Cannon Barrel (Iron barrel pointing forward through embrasure)
		makePart(model, {
			Name = "CannonBarrel_" .. i,
			Size = Vector3.new(2.4, 2.4, 9),
			CFrame = baseCF * CFrame.new(cx, 47.5, 7.5) * CFrame.Angles(math.rad(-6), 0, 0),
			BrickColor = colors.Ground,
		})
	end

	-- Flaming Cast-Iron Braziers
	local brazierPositions = {
		Vector3.new(-15, 47, 9),
		Vector3.new(15, 47, 9),
	}
	for i, bpos in brazierPositions do
		makePart(model, {
			Name = "BrazierPedestal_" .. i,
			Size = Vector3.new(3, 4, 3),
			CFrame = baseCF * CFrame.new(bpos),
			BrickColor = colors.PathRockTrim,
		})
		local coals = makePart(model, {
			Name = "BrazierCoals_" .. i,
			Size = Vector3.new(2.5, 1.5, 2.5),
			CFrame = baseCF * CFrame.new(bpos + Vector3.new(0, 2.5, 0)),
			BrickColor = colors.NeonElement,
			Material = Enum.Material.Neon,
			CanCollide = false,
			CanTouch = false,
			CanQuery = false,
			CastShadow = false,
		})
		makePointLight(coals, Color3.fromRGB(255, 60, 20), 3.5, 35)
	end

	-- Rear Craggy Basalt Skull Crest rising to Y: 64
	makePart(model, {
		Name = "SkullCrestRear",
		Size = Vector3.new(24, 14, 18),
		CFrame = baseCF * CFrame.new(0, 52, -14),
		BrickColor = colors.PathRockTrim,
	})
	makePart(model, {
		Name = "SkullCrestSpire",
		Size = Vector3.new(8, 8, 8),
		CFrame = baseCF * CFrame.new(0, 62, -14),
		BrickColor = colors.PathRockTrim,
	})

	-- Phase 2.3: stretch the skull span so the crest lands on the requested summit height
	applyVerticalScale(model, baseCF, targetHeight, SKULL_BASTION_DEFAULT_HEIGHT)

	return model
end

--------------------------------------------------------------------------------
-- 8. Smoking Volcanic Spire (Y: 92)
-- Stepped basalt caldera cone with walkable spiral hiking ridge to crater lip;
-- bubbling sunken magma lake with intense orange glow, and stratospheric ash plume.
--------------------------------------------------------------------------------

-- Phase 2.3: `options.height` (studs above the base CFrame) scales the caldera cone so
-- the rim crags land on the Burnt ceiling (Y: 104); nil keeps the legacy Y: 99 span.
-- The spiral hiking trail scales proportionally, preserving rim-to-summit climbability.
function LandmarkKit.createVolcanicSpire(
	cframe: CFrame?,
	palette: (Palette | BrickColorPalette)?,
	options: LandmarkOptions?
): Model
	local baseCF = cframe or CFrame.new()
	local colors = resolveBrickColors(palette, "BurntIsland")
	local targetHeight = (options and options.height) or VOLCANIC_SPIRE_DEFAULT_HEIGHT

	local model = Instance.new("Model")
	model.Name = "SmokingVolcanicSpire"

	-- Root Part
	local root = makePart(model, {
		Name = "RootPart",
		Size = Vector3.new(64, 2, 64),
		CFrame = baseCF * CFrame.new(0, 1, 0),
		BrickColor = colors.Ground,
	})
	model.PrimaryPart = root

	-- 5 Stepped Basalt Caldera Cones
	-- Cone Tier 1 (Y: 2 to 16)
	makePart(model, {
		Name = "VolcanoConeTier1",
		Size = Vector3.new(58, 14, 58),
		CFrame = baseCF * CFrame.new(0, 9, 0),
		BrickColor = colors.Ground,
	})
	-- Cone Tier 2 (Y: 16 to 32)
	makePart(model, {
		Name = "VolcanoConeTier2",
		Size = Vector3.new(46, 16, 46),
		CFrame = baseCF * CFrame.new(0, 24, 0),
		BrickColor = colors.Ground,
	})
	-- Cone Tier 3 (Y: 32 to 50)
	makePart(model, {
		Name = "VolcanoConeTier3",
		Size = Vector3.new(36, 18, 36),
		CFrame = baseCF * CFrame.new(0, 41, 0),
		BrickColor = colors.PathRockTrim,
	})
	-- Cone Tier 4 (Y: 50 to 68)
	makePart(model, {
		Name = "VolcanoConeTier4",
		Size = Vector3.new(28, 18, 28),
		CFrame = baseCF * CFrame.new(0, 59, 0),
		BrickColor = colors.Ground,
	})
	-- Cone Tier 5 Summit Caldera Wall (Y: 68 to 84)
	makePart(model, {
		Name = "SummitCalderaWall",
		Size = Vector3.new(22, 16, 22),
		CFrame = baseCF * CFrame.new(0, 76, 0),
		BrickColor = colors.PathRockTrim,
	})

	-- Walkable Spiral Hiking Ridge / Trail up the flanks of the volcano
	-- 16 stepped basalt platforms spiraling up from Y: 2 to the crater rim at Y: 80!
	local trailAngles = { 0, 25, 50, 75, 105, 135, 165, 200, 235, 270, 305, 340, 380, 420, 460, 500 }
	local startRadius = 28
	for i, deg in trailAngles do
		local rad = math.rad(deg)
		local currentRadius = startRadius - (i * 0.95)
		local x = math.cos(rad) * currentRadius
		local z = math.sin(rad) * currentRadius
		local y = 2 + (i * 4.8)

		makePart(model, {
			Name = "VolcanoTrailStep_" .. i,
			Size = Vector3.new(6, 1.4, 7),
			CFrame = baseCF * CFrame.new(x, y, z) * CFrame.Angles(0, -rad + math.rad(90), 0),
			BrickColor = colors.PathRockTrim,
			TopSurface = Enum.SurfaceType.Studs,
		})
	end

	-- Overlook Viewpoint Platform at Crater Lip (Walkable at Y: 79)
	makePart(model, {
		Name = "CraterOverlookLedge",
		Size = Vector3.new(9, 2, 9),
		CFrame = baseCF * CFrame.new(9, 79, 9),
		BrickColor = colors.PathRockTrim,
		TopSurface = Enum.SurfaceType.Studs,
	})

	-- Asymmetric Jagged Crater Rim Crags reaching Y: 92
	local rimCrags = {
		{ Vector3.new(-10, 86, -10), Vector3.new(6, 12, 6) },
		{ Vector3.new(10, 87, -10), Vector3.new(5, 14, 5) },
		{ Vector3.new(-10, 88, 10), Vector3.new(6, 16, 6) },
		{ Vector3.new(0, 90, -11), Vector3.new(5, 18, 5) },
	}
	for i, rc in rimCrags do
		makePart(model, {
			Name = "CraterRimCrag_" .. i,
			Size = rc[2],
			CFrame = baseCF * CFrame.new(rc[1]),
			BrickColor = colors.Ground,
		})
	end

	-- Sunken Molten Magma Lake (Y: 71)
	local magmaLake = makePart(model, {
		Name = "MoltenMagmaLake",
		Size = Vector3.new(14, 2, 14),
		CFrame = baseCF * CFrame.new(0, 71, 0),
		BrickColor = colors.NeonElement,
		Material = Enum.Material.Neon,
		CanCollide = false,
		CanTouch = false,
		CanQuery = false,
		CastShadow = false,
	})
	makePointLight(magmaLake, Color3.fromRGB(255, 100, 15), 5, 65)

	-- Stratospheric Smoking Ash Plume
	local ventNode = makePart(model, {
		Name = "VolcanicVentNode",
		Size = Vector3.new(4, 2, 4),
		CFrame = baseCF * CFrame.new(0, 73, 0),
		Transparency = 1,
		CanCollide = false,
		CanTouch = false,
		CanQuery = false,
		CastShadow = false,
	})
	local plumeEmitter = Instance.new("ParticleEmitter")
	plumeEmitter.Name = "AshPlumeEmitter"
	plumeEmitter.Color = ColorSequence.new(Color3.fromRGB(45, 40, 40), Color3.fromRGB(15, 15, 15))
	plumeEmitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 6),
		NumberSequenceKeypoint.new(0.5, 16),
		NumberSequenceKeypoint.new(1, 26),
	})
	plumeEmitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.2),
		NumberSequenceKeypoint.new(0.7, 0.4),
		NumberSequenceKeypoint.new(1, 1),
	})
	plumeEmitter.Lifetime = NumberRange.new(5, 9)
	plumeEmitter.Rate = 16
	plumeEmitter.Speed = NumberRange.new(22, 38)
	plumeEmitter.SpreadAngle = Vector2.new(12, 12)
	plumeEmitter.EmissionDirection = Enum.NormalId.Top
	plumeEmitter.Parent = ventNode

	-- Phase 2.3: stretch the caldera span so the rim crags land on the requested summit height
	applyVerticalScale(model, baseCF, targetHeight, VOLCANIC_SPIRE_DEFAULT_HEIGHT)

	return model
end

--------------------------------------------------------------------------------
-- 9. Cannon Battery & Rampart Pieces (Phase 2.3 addition, spec Phase 2.3 / Phase 3 §7)
-- Modular coastal-defense rampart run for Pirate Fort (ceiling Y: 78): crenellated
-- rear rampart wall with merlons, embrasured front parapet with firing gaps,
-- 1-4 iron cannons on a stud walkable deck, and flaming braziers. Island builders
-- may place multiple runs; pass `options.height` to match the local rampart ceiling
-- and `options.cannonCount` for emplacement density.
--------------------------------------------------------------------------------

function LandmarkKit.createCannonBattery(
	cframe: CFrame?,
	palette: (Palette | BrickColorPalette)?,
	options: CannonBatteryOptions?
): Model
	local baseCF = cframe or CFrame.new()
	local colors = resolveBrickColors(palette, "PirateFort")
	local opts: CannonBatteryOptions = options or {}
	local targetHeight = opts.height or CANNON_BATTERY_DEFAULT_HEIGHT
	local cannonCount = math.clamp(opts.cannonCount or 3, 1, 4)

	local model = Instance.new("Model")
	model.Name = "CannonBatteryRampart"

	-- Root Part: stud walkable battery deck (walkable surface at Y: 2, one step up)
	local root = makePart(model, {
		Name = "RootPart",
		Size = Vector3.new(46, 2, 20),
		CFrame = baseCF * CFrame.new(0, 1, 0),
		BrickColor = colors.StructuresWood,
		TopSurface = Enum.SurfaceType.Studs,
	})
	model.PrimaryPart = root

	-- Rear Rampart Wall (Y: 2 up to targetHeight - 3)
	local wallHeight = math.max(targetHeight - 5, 6)
	makePart(model, {
		Name = "RampartRearWall",
		Size = Vector3.new(46, wallHeight, 4),
		CFrame = baseCF * CFrame.new(0, 2 + wallHeight / 2, -8),
		BrickColor = colors.PathRockTrim,
	})

	-- Side Rampart Walls flanking the battery deck
	local sideWallHeight = math.max(wallHeight - 4, 4)
	for i, sx in { -21, 21 } do
		makePart(model, {
			Name = "RampartWall_" .. i,
			Size = Vector3.new(4, sideWallHeight, 20),
			CFrame = baseCF * CFrame.new(sx, 2 + sideWallHeight / 2, 0),
			BrickColor = colors.PathRockTrim,
		})
	end

	-- Crenellated Merlons crowning the rear wall (tops land exactly on targetHeight)
	for i, mx in { -18, -9, 0, 9, 18 } do
		makePart(model, {
			Name = "RampartMerlon_" .. i,
			Size = Vector3.new(6, 3, 4),
			CFrame = baseCF * CFrame.new(mx, targetHeight - 1.5, -8),
			BrickColor = colors.PathRockTrim,
		})
	end

	-- Embrasured Front Parapet with firing gaps aligned to each cannon
	local cannonX = {}
	for i = 1, cannonCount do
		local frac = (i - 1) / math.max(cannonCount - 1, 1)
		cannonX[i] = if cannonCount > 1 then -12 + frac * 24 else 0
	end
	local parapetX = {}
	for i = 1, cannonCount - 1 do
		table.insert(parapetX, (cannonX[i] + cannonX[i + 1]) / 2)
	end
	table.insert(parapetX, cannonX[1] - 6)
	table.insert(parapetX, cannonX[cannonCount] + 6)
	for i, px in parapetX do
		makePart(model, {
			Name = "EmbrasureParapet_" .. i,
			Size = Vector3.new(4, 3.5, 2),
			CFrame = baseCF * CFrame.new(px, 3.75, 8.5),
			BrickColor = colors.PathRockTrim,
		})
	end

	-- Coastal Defense Cannons (carriage + iron barrel aiming forward through the gap)
	for i, cx in cannonX do
		makePart(model, {
			Name = "CannonCarriage_" .. i,
			Size = Vector3.new(4, 2.5, 6),
			CFrame = baseCF * CFrame.new(cx, 3.25, 4),
			BrickColor = colors.StructuresWood,
		})
		makePart(model, {
			Name = "CannonBarrel_" .. i,
			Size = Vector3.new(2.4, 2.4, 9),
			CFrame = baseCF * CFrame.new(cx, 5.25, 7) * CFrame.Angles(math.rad(-6), 0, 0),
			BrickColor = colors.Ground,
		})
	end

	-- Flaming Cast-Iron Braziers (decorative: full C-9 query/touch/shadow flags)
	for i, bx in { -16, 16 } do
		makePart(model, {
			Name = "BrazierPedestal_" .. i,
			Size = Vector3.new(3, 4, 3),
			CFrame = baseCF * CFrame.new(bx, 4, 2),
			BrickColor = colors.PathRockTrim,
		})
		local coals = makePart(model, {
			Name = "BrazierCoals_" .. i,
			Size = Vector3.new(2.5, 1.5, 2.5),
			CFrame = baseCF * CFrame.new(bx, 6.75, 2),
			BrickColor = colors.NeonElement,
			Material = Enum.Material.Neon,
			CanCollide = false,
			CanTouch = false,
			CanQuery = false,
			CastShadow = false,
		})
		makePointLight(coals, Color3.fromRGB(255, 60, 20), 3.5, 35)
	end

	-- Unlike the 8 hero landmarks, this builder lays out natively against
	-- targetHeight (no post-scaling pass needed); CANNON_BATTERY_DEFAULT_HEIGHT
	-- only documents the legacy span when `options` is omitted.
	return model
end

return table.freeze(LandmarkKit)
