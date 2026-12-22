--!strict
-- FoliageKit.luau
-- Pure Luau factory functions returning foliage Models for island biomes.
--
-- Invariants:
-- 1. Tree trunks are solid (CanCollide = true, CastShadow = true).
-- 2. All NON-STRUCTURAL foliage parts (canopies, bushes, ground clutter,
--    dressing crates in clusters) enforce CanCollide = false, CanTouch = false,
--    CanQuery = false, CastShadow = false so boats and player cameras do not
--    snag (C-9 standard: no .Touched connections anywhere in this kit).
-- 3. Grown things vary: procedural yaw and tilt variations are applied.
-- 4. All parts are Anchored = true.
-- 5. Colors are consumed from Palettes.luau.
-- 6. Slope conformity (Spec Phase 2.4): every factory accepts an optional
--    SurfaceNormal and tilts its root upright relative to the surface
--    (upright on flat ground, adjusted on rock tiers) WITHOUT physics —
--    pure CFrame math, no raycasts at runtime, no .Touched, no physics deps.
-- 7. Clusters (Spec §3 Environmental Dressing Pass): palms, bushes and
--    decorative dressing crates distribute in asymmetrical clusters of 3-5
--    with randomized yaw and per-member scale variations.
-- 8. Part budget (Spec Phase 2.4): the <12,000 ceiling is the WHOLE
--    archipelago TOTAL (terrain + docks + landmarks + props + foliage
--    combined). This kit owns only a foliage SUB-budget,
--    FoliageKit.FOLIAGE_PART_BUDGET (3,000). Use
--    FoliageKit.estimateClusterParts plus Detail = "lean" to stay inside it.

local Palettes = require(script.Parent.Palettes)
-- PropsKit is FROZEN (Spec Phase 2.5). We only CONSUME PropsKit.createCrate
-- read-only for decorative crate clusters; we never mutate its source.
local PropsKit = require(script.Parent.PropsKit)

export type Palette = Palettes.Palette
export type BrickColorPalette = Palettes.BrickColorPalette
export type BiomeId = Palettes.BiomeId

-- Detail level for a factory. "full" (default) preserves legacy part counts;
-- "lean" trims decorative sub-parts (extra fronds/puffs/petals) to keep the
-- foliage build under FoliageKit.FOLIAGE_PART_BUDGET.
export type DetailLevel = "full" | "lean"

-- Options shared by every foliage factory. All fields optional; omitting any
-- preserves the pre-Phase-2.4 behavior exactly (backward compatible).
export type FoliageOptions = {
	Seed: number?,
	Scale: number?,
	Variation: number?,
	ColorOverride: (Color3 | BrickColor)?,
	-- Unit (or near-unit) surface normal of the ground the foliage sits on.
	-- When provided, the model's root tilts so it stands perpendicular to the
	-- slope (clamped to FoliageKit.MAX_SLOPE_TILT_DEG) — e.g. palms leaning
	-- correctly on chamfered rock tiers. Nil = upright on flat ground.
	SurfaceNormal: Vector3?,
	-- "lean" trims decorative sub-parts for part-budget headroom.
	Detail: DetailLevel?,
}

-- What kind of dressing cluster to build (Spec §3: palms, bushes, crates).
export type ClusterVariant = "Palm" | "Bush" | "Crate"

-- Options for cluster builders. Count defaults to a seeded 3-5 roll, Spread
-- defaults per variant (studs, member center distance from cluster anchor).
export type ClusterOptions = FoliageOptions & {
	-- Members in the cluster; clamped to [3, 5] per spec.
	Count: number?,
	-- Radius (studs) of the asymmetrical scatter disc around the anchor.
	Spread: number?,
	-- Crates only: strip collision/touch/shadow from crate parts so dressing
	-- crates never snag boats or cameras. Default true (they are decorative).
	NonCollidable: boolean?,
}

export type PrototypeDef = {
	name: string,
	weight: number,
	minScale: number,
	maxScale: number,
}

export type ScatterPoint = {
	position: Vector3,
	normal: Vector3,
}

export type ScatterInstancedOptions = {
	AssetFolder: Instance,
	Prototypes: { PrototypeDef },
	Points: { ScatterPoint },
	Parent: Instance,
	Seed: number?,
}

local FoliageKit = {}

local function resolveColor(c: any): (Color3, BrickColor)
	if typeof(c) == "Color3" then
		return c, BrickColor.new(c)
	elseif typeof(c) == "BrickColor" then
		return c.Color, c
	end
	local fallback = Color3.fromRGB(163, 162, 165)
	return fallback, BrickColor.new(fallback)
end

local function resolvePalette(paletteInput: (Palette | BrickColorPalette | BiomeId | string)?): any
	if type(paletteInput) == "table" and (paletteInput :: any).Foliage ~= nil then
		return paletteInput
	end

	if type(paletteInput) == "string" then
		return Palettes.get(paletteInput)
	end

	return Palettes.HarborBay
end

--------------------------------------------------------------------------------
-- SLOPE CONFORMITY (Spec Phase 2.4) — pure CFrame math, no physics
--------------------------------------------------------------------------------

-- Maximum tilt (degrees) a root may take relative to world-up when conforming
-- to a slope. Keeps trees "adjusted but standing" even on steep 45-degree
-- chamfered rock tiers instead of lying flush against them.
local MAX_SLOPE_TILT_DEG = 40
FoliageKit.MAX_SLOPE_TILT_DEG = MAX_SLOPE_TILT_DEG

-- Foliage sub-budget (Spec Phase 2.4). The spec's <12,000 figure is the WHOLE
-- archipelago TOTAL (terrain + docks + landmarks + props + foliage combined);
-- foliage's share of that ceiling is 3,000. All builders' foliage output
-- combined must stay below this count.
local FOLIAGE_PART_BUDGET = 3000
FoliageKit.FOLIAGE_PART_BUDGET = FOLIAGE_PART_BUDGET

-- Tilts `baseCF` so its up-vector aligns with `normal` (world-space surface
-- normal), clamped to MAX_SLOPE_TILT_DEG. No raycasts, no physics, fully
-- deterministic. Returns baseCF unchanged when normal is nil/degenerate or
-- the ground is already flat (normal ~= world up).
local function conformToSlope(baseCF: CFrame, normal: Vector3?, maxTiltDeg: number): CFrame
	if not normal or normal.Magnitude < 1e-4 then
		return baseCF
	end
	local n = normal.Unit
	local up = Vector3.new(0, 1, 0)
	local dot = math.clamp(up:Dot(n), -1, 1)
	if dot > 0.999 then
		return baseCF -- flat ground: stay upright
	end
	local angle = math.min(math.acos(dot), math.rad(maxTiltDeg))
	local axis = up:Cross(n)
	if axis.Magnitude < 1e-4 then
		axis = Vector3.new(1, 0, 0) -- normal ~ opposite of up: pick a stable axis
	else
		axis = axis.Unit
	end
	-- Apply the tilt in WORLD space about the anchor position, NOT in the
	-- anchor's local frame: `axis` is a world-space vector, and builders
	-- routinely pass CFrames carrying yaw (CFrame.new(...) * CFrame.Angles).
	-- Multiplying on the right (baseCF * fromAxisAngle(...)) would rotate the
	-- lean direction by that yaw, making trees lean the wrong way on slopes.
	-- Composition `CFrame.new(pos) * fromAxisAngle(axis, angle) * baseCF.Rotation`
	-- preserves the anchor position AND its yaw while leaning it toward the
	-- slope along the world-space tilt axis.
	return CFrame.new(baseCF.Position) * CFrame.fromAxisAngle(axis, angle) * baseCF.Rotation
end

-- Reads the Detail option; nil/unset means legacy "full" detail.
local function isLean(options: FoliageOptions?): boolean
	local detail = if options then options.Detail else nil
	return detail == "lean"
end

-- Reads the SurfaceNormal option (nil-safe).
local function getSurfaceNormal(options: FoliageOptions?): Vector3?
	return if options then options.SurfaceNormal else nil
end

local function makePart(
	parent: Instance,
	name: string,
	size: Vector3,
	cframe: CFrame,
	colorInput: any,
	material: Enum.Material?,
	shape: Enum.PartType?
): Part
	local col3, bCol = resolveColor(colorInput)
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	part.Color = col3
	part.BrickColor = bCol
	part.Material = material or Enum.Material.SmoothPlastic
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	if shape then
		part.Shape = shape
	end
	part.Parent = parent
	return part
end

local function makeWedge(
	parent: Instance,
	name: string,
	size: Vector3,
	cframe: CFrame,
	colorInput: any,
	material: Enum.Material?
): WedgePart
	local col3, bCol = resolveColor(colorInput)
	local wedge = Instance.new("WedgePart")
	wedge.Name = name
	wedge.Size = size
	wedge.CFrame = cframe
	wedge.Color = col3
	wedge.BrickColor = bCol
	wedge.Material = material or Enum.Material.SmoothPlastic
	wedge.Anchored = true
	wedge.TopSurface = Enum.SurfaceType.Smooth
	wedge.BottomSurface = Enum.SurfaceType.Smooth
	wedge.Parent = parent
	return wedge
end

-- Solid trunk part: CanCollide = true, CastShadow = true
local function makeTrunkPart(
	parent: Instance,
	name: string,
	size: Vector3,
	cframe: CFrame,
	colorInput: any,
	material: Enum.Material?,
	shape: Enum.PartType?
): Part
	local part = makePart(parent, name, size, cframe, colorInput, material, shape)
	part.CanCollide = true
	part.CanTouch = true
	part.CanQuery = true
	part.CastShadow = true
	return part
end

local function makeTrunkWedge(
	parent: Instance,
	name: string,
	size: Vector3,
	cframe: CFrame,
	colorInput: any,
	material: Enum.Material?
): WedgePart
	local wedge = makeWedge(parent, name, size, cframe, colorInput, material)
	wedge.CanCollide = true
	wedge.CanTouch = true
	wedge.CanQuery = true
	wedge.CastShadow = true
	return wedge
end

-- Decorative canopy/foliage part: non-colliding, non-touch, non-query, no shadow
local function makeFoliagePart(
	parent: Instance,
	name: string,
	size: Vector3,
	cframe: CFrame,
	colorInput: any,
	material: Enum.Material?,
	shape: Enum.PartType?
): Part
	local part = makePart(parent, name, size, cframe, colorInput, material, shape)
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	return part
end

local function makeFoliageWedge(
	parent: Instance,
	name: string,
	size: Vector3,
	cframe: CFrame,
	colorInput: any,
	material: Enum.Material?
): WedgePart
	local wedge = makeWedge(parent, name, size, cframe, colorInput, material)
	wedge.CanCollide = false
	wedge.CanTouch = false
	wedge.CanQuery = false
	wedge.CastShadow = false
	return wedge
end

--------------------------------------------------------------------------------
-- 1. TREES & LARGE FLORA
--------------------------------------------------------------------------------

-- Chunky Palm Tree
-- Sweeping curved trunk segments, decorative coconuts, and arching droop fronds.
-- CHANGED (Phase 2.4): options.SurfaceNormal conforms the root to part/terrain
-- slopes (upright on flat ground, clamped lean on rock tiers); options.Detail
-- = "lean" trims fronds 6->4 and coconuts 3->2 for part-budget headroom.
function FoliageKit.createPalmTree(cframe: CFrame?, paletteInput: (Palette | BiomeId)?, options: FoliageOptions?): Model
	local palette = resolvePalette(paletteInput)
	local scale = if options and options.Scale then options.Scale else 1
	local seed = if options and options.Seed then options.Seed else 42
	local variation = if options and options.Variation ~= nil then options.Variation else 1
	local foliageColor = if options and options.ColorOverride then options.ColorOverride else palette.Foliage
	local lean = isLean(options)
	local rng = Random.new(seed)

	local model = Instance.new("Model")
	model.Name = "PalmTree"

	local baseCF = conformToSlope(cframe or CFrame.identity, getSurfaceNormal(options), MAX_SLOPE_TILT_DEG)
	local naturalYaw = CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
	local naturalTilt =
		CFrame.Angles(rng:NextNumber(-0.05, 0.05) * variation, 0, rng:NextNumber(-0.05, 0.05) * variation)
	local rootCF = baseCF * naturalYaw * naturalTilt

	-- Curve direction for the trunk sweep
	local curveAngle = rng:NextNumber(0, math.pi * 2)
	local curveDir = Vector3.new(math.cos(curveAngle), 0, math.sin(curveAngle))

	-- Trunk segments
	local segmentCount = 5
	local currentOffset = Vector3.zero
	local currentTilt = 0
	local trunkPrimaryPart: Part? = nil

	for i = 1, segmentCount do
		local segHeight = (3.2 - (i - 1) * 0.2) * scale
		local segRadius = (2.2 - (i - 1) * 0.18) * scale
		currentTilt = currentTilt + (0.04 + (i * 0.015)) * variation

		local segCenter = currentOffset + Vector3.new(0, segHeight * 0.5, 0)
		local segTiltCF = CFrame.Angles(curveDir.Z * currentTilt, 0, -curveDir.X * currentTilt)
		local partCF = rootCF * CFrame.new(segCenter) * segTiltCF

		local trunkSeg = makeTrunkPart(
			model,
			"TrunkSeg_" .. i,
			Vector3.new(segRadius, segHeight, segRadius),
			partCF,
			palette.StructuresWood,
			Enum.Material.SmoothPlastic
		)

		if i == 1 then
			trunkPrimaryPart = trunkSeg
		end

		currentOffset = currentOffset
			+ (segTiltCF:VectorToWorldSpace(Vector3.new(0, segHeight, 0)))
			+ (curveDir * (0.35 * scale * variation))
	end

	-- Crown position at the top of the final trunk segment
	local crownCF = rootCF * CFrame.new(currentOffset)

	-- Coconuts (decorative, non-colliding); lean detail drops to 2
	local coconutColor = BrickColor.new("Dark orange")
	local coconutCount = if lean then 2 else 3
	for i = 1, coconutCount do
		local nutAngle = (i - 1) * (math.pi * 2 / 3) + 0.3
		local nutOffset = Vector3.new(math.cos(nutAngle) * 0.8 * scale, -0.4 * scale, math.sin(nutAngle) * 0.8 * scale)
		makeFoliagePart(
			model,
			"Coconut_" .. i,
			Vector3.new(1.1 * scale, 1.1 * scale, 1.1 * scale),
			crownCF * CFrame.new(nutOffset),
			coconutColor,
			Enum.Material.SmoothPlastic,
			Enum.PartType.Ball
		)
	end

	-- Palm Fronds (6 radial directions; lean detail trims to 4)
	local frondCount = if lean then 4 else 6
	for i = 1, frondCount do
		local frondYaw = (i - 1) * (math.pi * 2 / frondCount) + rng:NextNumber(-0.15, 0.15)
		local frondBaseCF = crownCF * CFrame.Angles(0, frondYaw, 0)

		-- Inner frond (arching upwards and outwards)
		local innerLength = 4.2 * scale
		local innerWidth = 1.9 * scale
		local innerThickness = 0.35 * scale
		local innerCF = frondBaseCF
			* CFrame.Angles(math.rad(18 + rng:NextNumber(-3, 3) * variation), 0, 0)
			* CFrame.new(0, innerThickness * 0.5, innerLength * 0.5)

		makeFoliagePart(
			model,
			"FrondInner_" .. i,
			Vector3.new(innerWidth, innerThickness, innerLength),
			innerCF,
			foliageColor
		)

		-- Outer droop frond (drooping downward)
		local outerLength = 3.6 * scale
		local outerWidth = 1.5 * scale
		local outerThickness = 0.3 * scale
		local outerCF = frondBaseCF
			* CFrame.new(0, 0, innerLength)
			* CFrame.Angles(math.rad(-22 + rng:NextNumber(-4, 4) * variation), 0, 0)
			* CFrame.new(0, -outerThickness * 0.5, outerLength * 0.5)

		makeFoliagePart(
			model,
			"FrondOuter_" .. i,
			Vector3.new(outerWidth, outerThickness, outerLength),
			outerCF,
			foliageColor
		)

		-- Drooping tip wedge
		local tipLength = 2.4 * scale
		local tipWidth = 1.1 * scale
		local tipThickness = 0.25 * scale
		local tipCF = frondBaseCF
			* CFrame.new(0, 0, innerLength + outerLength * 0.85)
			* CFrame.Angles(math.rad(-42 + rng:NextNumber(-5, 5) * variation), 0, 0)
			* CFrame.new(0, -tipThickness * 0.5, tipLength * 0.5)

		makeFoliageWedge(model, "FrondTip_" .. i, Vector3.new(tipWidth, tipThickness, tipLength), tipCF, foliageColor)
	end

	model.PrimaryPart = trunkPrimaryPart
	return model
end

-- Cherry Blossom Tree
-- Sculpted dark wood branching trunk with billowing blossom cloud clusters.
function FoliageKit.createCherryBlossomTree(
	cframe: CFrame?,
	paletteInput: (Palette | BiomeId)?,
	options: FoliageOptions?
): Model
	local palette = resolvePalette(paletteInput)
	local scale = if options and options.Scale then options.Scale else 1
	local seed = if options and options.Seed then options.Seed else 108
	local variation = if options and options.Variation ~= nil then options.Variation else 1
	local blossomColor = if options and options.ColorOverride then options.ColorOverride else palette.Foliage
	local lean = isLean(options)
	local rng = Random.new(seed)

	local model = Instance.new("Model")
	model.Name = "CherryBlossomTree"

	local baseCF = conformToSlope(cframe or CFrame.identity, getSurfaceNormal(options), MAX_SLOPE_TILT_DEG)
	local naturalYaw = CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
	local naturalTilt =
		CFrame.Angles(rng:NextNumber(-0.04, 0.04) * variation, 0, rng:NextNumber(-0.04, 0.04) * variation)
	local rootCF = baseCF * naturalYaw * naturalTilt

	-- Base main trunk
	local trunkHeight = 6.5 * scale
	local trunkSize = Vector3.new(2.8 * scale, trunkHeight, 2.8 * scale)
	local trunkPart = makeTrunkPart(
		model,
		"TrunkBase",
		trunkSize,
		rootCF * CFrame.new(0, trunkHeight * 0.5, 0),
		palette.StructuresWood,
		Enum.Material.SmoothPlastic
	)
	model.PrimaryPart = trunkPart

	-- Branch definitions (angleX, angleY, angleZ, length, width, offsetFromTrunkTop)
	local branches = {
		{ rx = 24, ry = 35, rz = 10, length = 5.2, width = 2.0, offset = Vector3.new(0.6, -0.8, 0.4) },
		{ rx = -18, ry = -50, rz = -14, length = 4.8, width = 1.8, offset = Vector3.new(-0.5, -1.2, -0.5) },
		{ rx = 8, ry = 140, rz = -20, length = 4.4, width = 1.7, offset = Vector3.new(-0.3, -0.5, 0.6) },
		{ rx = -12, ry = 80, rz = 15, length = 4.0, width = 1.5, offset = Vector3.new(0.4, 0.2, -0.4) },
	}

	for i, b in ipairs(branches) do
		local branchRot = CFrame.Angles(
			math.rad(b.rx + rng:NextNumber(-4, 4) * variation),
			math.rad(b.ry + rng:NextNumber(-8, 8) * variation),
			math.rad(b.rz + rng:NextNumber(-4, 4) * variation)
		)
		local branchOrigin = Vector3.new(0, trunkHeight, 0) + (b.offset * scale)
		local bLength = b.length * scale
		local bWidth = b.width * scale

		local branchCF = rootCF * CFrame.new(branchOrigin) * branchRot * CFrame.new(0, bLength * 0.5, 0)
		makeTrunkPart(
			model,
			"Branch_" .. i,
			Vector3.new(bWidth, bLength, bWidth),
			branchCF,
			palette.StructuresWood,
			Enum.Material.SmoothPlastic
		)
	end

	-- Volumetric billowing blossom clusters
	local puffConfigs = {
		{ size = Vector3.new(7.5, 5.0, 7.5), offset = Vector3.new(0, 3.2, 0) },
		{ size = Vector3.new(6.0, 4.2, 6.0), offset = Vector3.new(2.4, 2.6, 1.8) },
		{ size = Vector3.new(5.8, 4.0, 5.8), offset = Vector3.new(-2.2, 2.8, -1.6) },
		{ size = Vector3.new(5.4, 3.8, 5.4), offset = Vector3.new(-1.6, 2.0, 2.2) },
		{ size = Vector3.new(5.2, 3.6, 5.2), offset = Vector3.new(2.0, 1.8, -2.0) },
		{ size = Vector3.new(4.6, 3.2, 4.6), offset = Vector3.new(0, 5.0, 0) },
	}

	-- Lean detail keeps only the first 4 puffs (part-budget headroom)
	local puffCount = if lean then 4 else #puffConfigs
	for i = 1, puffCount do
		local puff = puffConfigs[i]
		local pSize = puff.size * scale
		local pOffset = (
			puff.offset
			+ Vector3.new(
				rng:NextNumber(-0.4, 0.4) * variation,
				rng:NextNumber(-0.3, 0.3) * variation,
				rng:NextNumber(-0.4, 0.4) * variation
			)
		) * scale

		local puffCF = rootCF
			* CFrame.new(Vector3.new(0, trunkHeight, 0) + pOffset)
			* CFrame.Angles(rng:NextNumber(-0.1, 0.1), rng:NextNumber(0, math.pi * 2), rng:NextNumber(-0.1, 0.1))

		makeFoliagePart(model, "BlossomPuff_" .. i, pSize, puffCF, blossomColor, Enum.Material.SmoothPlastic)
	end

	-- Subtle fallen blossom petal flakes around the base (lean: 3)
	local petalFlakeCount = if lean then 3 else 5
	for i = 1, petalFlakeCount do
		local petalDist = rng:NextNumber(1.8, 4.5) * scale
		local petalAngle = rng:NextNumber(0, math.pi * 2)
		local petalPos = rootCF
			* CFrame.new(math.cos(petalAngle) * petalDist, 0.03, math.sin(petalAngle) * petalDist)
			* CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)

		local pWidth = rng:NextNumber(0.8, 1.3) * scale
		makeFoliagePart(model, "PetalFlake_" .. i, Vector3.new(pWidth, 0.05, pWidth * 0.8), petalPos, blossomColor)
	end

	return model
end

-- Dense Jungle Canopy Tree
-- Massive towering trunk with buttress root wedges, multi-tiered umbrella canopies, and hanging vines.
-- CHANGED (Phase 2.4): options.SurfaceNormal slope conformity; options.Detail
-- = "lean" trims hanging vines 5->3.
function FoliageKit.createJungleTree(
	cframe: CFrame?,
	paletteInput: (Palette | BiomeId)?,
	options: FoliageOptions?
): Model
	local palette = resolvePalette(paletteInput)
	local scale = if options and options.Scale then options.Scale else 1
	local seed = if options and options.Seed then options.Seed else 256
	local variation = if options and options.Variation ~= nil then options.Variation else 1
	local canopyColor = if options and options.ColorOverride then options.ColorOverride else palette.Foliage
	local lean = isLean(options)
	local rng = Random.new(seed)

	local model = Instance.new("Model")
	model.Name = "JungleTree"

	local baseCF = conformToSlope(cframe or CFrame.identity, getSurfaceNormal(options), MAX_SLOPE_TILT_DEG)
	local naturalYaw = CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
	local naturalTilt =
		CFrame.Angles(rng:NextNumber(-0.03, 0.03) * variation, 0, rng:NextNumber(-0.03, 0.03) * variation)
	local rootCF = baseCF * naturalYaw * naturalTilt

	-- Massive Main Trunk (Solid)
	local trunkHeight = 19.0 * scale
	local trunkThickness = 4.6 * scale
	local mainTrunk = makeTrunkPart(
		model,
		"TrunkColumn",
		Vector3.new(trunkThickness, trunkHeight, trunkThickness),
		rootCF * CFrame.new(0, trunkHeight * 0.5, 0),
		palette.StructuresWood,
		Enum.Material.SmoothPlastic
	)
	model.PrimaryPart = mainTrunk

	-- Buttress Roots (4 cardinal flaring wedges)
	local rootConfigs = {
		{ yaw = 0, length = 4.8, height = 7.5, width = 1.6 },
		{ yaw = 90, length = 4.2, height = 6.5, width = 1.5 },
		{ yaw = 180, length = 5.2, height = 8.0, width = 1.7 },
		{ yaw = 270, length = 4.5, height = 7.0, width = 1.5 },
	}

	for i, r in ipairs(rootConfigs) do
		local rYaw = math.rad(r.yaw + rng:NextNumber(-6, 6) * variation)
		local rHeight = r.height * scale
		local rLength = r.length * scale
		local rWidth = r.width * scale

		local rootWedgeCF = rootCF
			* CFrame.Angles(0, rYaw, 0)
			* CFrame.new(0, rHeight * 0.5, (trunkThickness * 0.5) + (rLength * 0.5))
			* CFrame.Angles(0, math.pi, 0) -- Orient wedge slope outward

		makeTrunkWedge(
			model,
			"ButtressRoot_" .. i,
			Vector3.new(rWidth, rHeight, rLength),
			rootWedgeCF,
			palette.StructuresWood
		)
	end

	-- Multi-tiered Umbrella Canopies (Non-colliding)
	local canopyTiers = {
		-- Lower Tier Shelves
		{
			size = Vector3.new(11.0, 2.6, 10.0),
			offset = Vector3.new(3.5, 13.5, 2.0),
			rot = Vector3.new(0.04, 0.2, -0.05),
		},
		{
			size = Vector3.new(10.5, 2.4, 11.0),
			offset = Vector3.new(-3.2, 14.5, -2.5),
			rot = Vector3.new(-0.05, -0.4, 0.03),
		},
		-- Main Broad Rainforest Ceiling
		{
			size = Vector3.new(18.5, 3.8, 17.5),
			offset = Vector3.new(0, 18.5, 0),
			rot = Vector3.new(0, 0, 0),
		},
		-- Upper Crown Dome
		{
			size = Vector3.new(12.5, 3.2, 12.5),
			offset = Vector3.new(0.5, 21.5, -0.5),
			rot = Vector3.new(0.02, 0.5, -0.03),
		},
		-- Summit Cap
		{
			size = Vector3.new(7.0, 2.2, 7.0),
			offset = Vector3.new(0, 23.5, 0),
			rot = Vector3.new(0, 0, 0),
		},
	}

	for i, tier in ipairs(canopyTiers) do
		local tSize = tier.size * scale
		local tOffset = (
			tier.offset
			+ Vector3.new(
				rng:NextNumber(-0.5, 0.5) * variation,
				rng:NextNumber(-0.3, 0.3) * variation,
				rng:NextNumber(-0.5, 0.5) * variation
			)
		) * scale

		local tierCF = rootCF
			* CFrame.new(tOffset)
			* CFrame.Angles(
				tier.rot.X + rng:NextNumber(-0.04, 0.04) * variation,
				tier.rot.Y + rng:NextNumber(-0.1, 0.1),
				tier.rot.Z + rng:NextNumber(-0.04, 0.04) * variation
			)

		makeFoliagePart(model, "CanopyTier_" .. i, tSize, tierCF, canopyColor)
	end

	-- Hanging Vines (Slender trailing tendrils, non-colliding; lean: 3)
	local vineCount = if lean then 3 else 5
	for i = 1, vineCount do
		local vAngle = (i - 1) * (math.pi * 2 / vineCount) + rng:NextNumber(-0.2, 0.2)
		local vRadius = rng:NextNumber(6.0, 8.5) * scale
		local vHeight = rng:NextNumber(5.5, 8.5) * scale
		local vPos = Vector3.new(math.cos(vAngle) * vRadius, 17.5 * scale - (vHeight * 0.5), math.sin(vAngle) * vRadius)

		local vineCF = rootCF
			* CFrame.new(vPos)
			* CFrame.Angles(rng:NextNumber(-0.08, 0.08), 0, rng:NextNumber(-0.08, 0.08))

		makeFoliagePart(model, "HangingVine_" .. i, Vector3.new(0.4 * scale, vHeight, 0.4 * scale), vineCF, canopyColor)
	end

	return model
end

-- Charred Burnt Tree
-- Scorched gnarled leafless trunk with jagged broken branches and smoldering neon embers.
-- CHANGED (Phase 2.4): options.SurfaceNormal slope conformity.
function FoliageKit.createBurntTree(
	cframe: CFrame?,
	paletteInput: (Palette | BiomeId)?,
	options: FoliageOptions?
): Model
	local palette = resolvePalette(paletteInput)
	local scale = if options and options.Scale then options.Scale else 1
	local seed = if options and options.Seed then options.Seed else 666
	local variation = if options and options.Variation ~= nil then options.Variation else 1
	local emberColor = if options and options.ColorOverride then options.ColorOverride else palette.NeonElement
	local rng = Random.new(seed)

	local model = Instance.new("Model")
	model.Name = "BurntTree"

	local baseCF = conformToSlope(cframe or CFrame.identity, getSurfaceNormal(options), MAX_SLOPE_TILT_DEG)
	local naturalYaw = CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
	local naturalTilt =
		CFrame.Angles(rng:NextNumber(-0.06, 0.06) * variation, 0, rng:NextNumber(-0.06, 0.06) * variation)
	local rootCF = baseCF * naturalYaw * naturalTilt

	-- Charcoal wood color for burnt island
	local charredColor = palette.StructuresWood

	-- Lower twisted trunk (Solid)
	local lowerHeight = 5.5 * scale
	local lowerSize = Vector3.new(2.4 * scale, lowerHeight, 2.4 * scale)
	local lowerTilt = CFrame.Angles(math.rad(8 * variation), 0, math.rad(-5 * variation))
	local lowerCF = rootCF * CFrame.new(0, lowerHeight * 0.5, 0) * lowerTilt

	local lowerTrunk = makeTrunkPart(model, "TrunkLower", lowerSize, lowerCF, charredColor, Enum.Material.SmoothPlastic)
	model.PrimaryPart = lowerTrunk

	-- Mid twisted trunk (Solid)
	local midHeight = 5.0 * scale
	local midSize = Vector3.new(1.8 * scale, midHeight, 1.8 * scale)
	local midTilt = CFrame.Angles(math.rad(-14 * variation), math.rad(25), math.rad(10 * variation))
	local midOrigin = lowerCF * CFrame.new(0, lowerHeight * 0.5, 0)
	local midCF = midOrigin * midTilt * CFrame.new(0, midHeight * 0.5, 0)

	makeTrunkPart(model, "TrunkMid", midSize, midCF, charredColor, Enum.Material.SmoothPlastic)

	-- Bare jagged splinter branches (Solid)
	local branchSpecs = {
		{ rx = 35, ry = 40, rz = -15, length = 3.8, width = 1.1, offset = Vector3.new(0.3, -1.0, 0.2) },
		{ rx = -40, ry = -60, rz = 25, length = 4.2, width = 1.0, offset = Vector3.new(-0.2, -0.4, -0.3) },
		{ rx = 20, ry = 160, rz = 30, length = 3.2, width = 0.9, offset = Vector3.new(0.1, 0.8, 0.2) },
		{ rx = -25, ry = 110, rz = -35, length = 3.5, width = 0.8, offset = Vector3.new(-0.2, 1.4, -0.1) },
	}

	for i, b in ipairs(branchSpecs) do
		local bRot = CFrame.Angles(
			math.rad(b.rx + rng:NextNumber(-6, 6) * variation),
			math.rad(b.ry + rng:NextNumber(-10, 10)),
			math.rad(b.rz + rng:NextNumber(-6, 6) * variation)
		)
		local bLength = b.length * scale
		local bWidth = b.width * scale

		local branchCF = midCF * CFrame.new(b.offset * scale) * bRot * CFrame.new(0, bLength * 0.5, 0)

		makeTrunkPart(model, "BareBranch_" .. i, Vector3.new(bWidth, bLength, bWidth), branchCF, charredColor)
	end

	-- Glowing Ember Fissures / Veins (Neon, non-colliding)
	local emberSpots = {
		Vector3.new(0.6 * scale, lowerHeight * 0.35, 0.5 * scale),
		Vector3.new(-0.5 * scale, lowerHeight * 0.7, -0.4 * scale),
		Vector3.new(0.3 * scale, lowerHeight + midHeight * 0.4, -0.3 * scale),
		Vector3.new(-0.2 * scale, lowerHeight + midHeight * 0.8, 0.4 * scale),
	}

	for i, spot in ipairs(emberSpots) do
		local emberCF = rootCF
			* CFrame.new(spot)
			* CFrame.Angles(rng:NextNumber(-0.3, 0.3), rng:NextNumber(0, math.pi * 2), rng:NextNumber(-0.3, 0.3))

		makeFoliagePart(
			model,
			"EmberVein_" .. i,
			Vector3.new(0.35 * scale, 1.4 * scale, 0.35 * scale),
			emberCF,
			emberColor,
			Enum.Material.Neon
		)
	end

	return model
end

-- Desert Cactus
-- Iconic chunky saguaro cactus with ribbed main column, asymmetric arms, and desert blossom.
-- CHANGED (Phase 2.4): options.SurfaceNormal slope conformity.
function FoliageKit.createCactus(cframe: CFrame?, paletteInput: (Palette | BiomeId)?, options: FoliageOptions?): Model
	local palette = resolvePalette(paletteInput)
	local scale = if options and options.Scale then options.Scale else 1
	local seed = if options and options.Seed then options.Seed else 314
	local variation = if options and options.Variation ~= nil then options.Variation else 1
	local cactusColor = if options and options.ColorOverride then options.ColorOverride else palette.Foliage
	local rng = Random.new(seed)

	local model = Instance.new("Model")
	model.Name = "Cactus"

	local baseCF = conformToSlope(cframe or CFrame.identity, getSurfaceNormal(options), MAX_SLOPE_TILT_DEG)
	local naturalYaw = CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
	local naturalTilt =
		CFrame.Angles(rng:NextNumber(-0.04, 0.04) * variation, 0, rng:NextNumber(-0.04, 0.04) * variation)
	local rootCF = baseCF * naturalYaw * naturalTilt

	-- Main ribbed stem (Solid)
	local stemHeight = 10.0 * scale
	local stemWidth = 2.4 * scale
	local mainStem = makeTrunkPart(
		model,
		"CactusStem",
		Vector3.new(stemWidth, stemHeight, stemWidth),
		rootCF * CFrame.new(0, stemHeight * 0.5, 0),
		cactusColor,
		Enum.Material.SmoothPlastic
	)
	model.PrimaryPart = mainStem

	-- Rounded cap on top
	makeFoliagePart(
		model,
		"CactusCap",
		Vector3.new(stemWidth * 0.9, 1.0 * scale, stemWidth * 0.9),
		rootCF * CFrame.new(0, stemHeight + 0.5 * scale, 0),
		cactusColor,
		Enum.Material.SmoothPlastic,
		Enum.PartType.Ball
	)

	-- Left Saguaro Arm (Branching horizontally then vertically)
	local leftY = (4.8 + rng:NextNumber(-0.4, 0.4) * variation) * scale
	local armHLength = 2.2 * scale
	local armThickness = 1.6 * scale
	local leftVHeight = (4.2 + rng:NextNumber(-0.5, 0.5) * variation) * scale

	-- Horizontal connector
	makeFoliagePart(
		model,
		"ArmLeft_H",
		Vector3.new(armHLength, armThickness, armThickness),
		rootCF * CFrame.new(-(stemWidth * 0.5 + armHLength * 0.5), leftY, 0),
		cactusColor
	)
	-- Vertical arm
	makeFoliagePart(
		model,
		"ArmLeft_V",
		Vector3.new(armThickness, leftVHeight, armThickness),
		rootCF * CFrame.new(-(stemWidth * 0.5 + armHLength), leftY + (leftVHeight * 0.5) - (armThickness * 0.5), 0),
		cactusColor
	)
	-- Arm left cap
	makeFoliagePart(
		model,
		"ArmLeft_Cap",
		Vector3.new(armThickness * 0.9, 0.8 * scale, armThickness * 0.9),
		rootCF
			* CFrame.new(-(stemWidth * 0.5 + armHLength), leftY + leftVHeight - (armThickness * 0.5) + 0.4 * scale, 0),
		cactusColor,
		Enum.Material.SmoothPlastic,
		Enum.PartType.Ball
	)

	-- Right Saguaro Arm (Asymmetric, higher up)
	local rightY = (6.4 + rng:NextNumber(-0.4, 0.4) * variation) * scale
	local rightHLength = 2.0 * scale
	local rightThickness = 1.5 * scale
	local rightVHeight = (3.4 + rng:NextNumber(-0.4, 0.4) * variation) * scale

	makeFoliagePart(
		model,
		"ArmRight_H",
		Vector3.new(rightHLength, rightThickness, rightThickness),
		rootCF * CFrame.new(stemWidth * 0.5 + rightHLength * 0.5, rightY, 0),
		cactusColor
	)
	makeFoliagePart(
		model,
		"ArmRight_V",
		Vector3.new(rightThickness, rightVHeight, rightThickness),
		rootCF * CFrame.new(stemWidth * 0.5 + rightHLength, rightY + (rightVHeight * 0.5) - (rightThickness * 0.5), 0),
		cactusColor
	)
	makeFoliagePart(
		model,
		"ArmRight_Cap",
		Vector3.new(rightThickness * 0.9, 0.7 * scale, rightThickness * 0.9),
		rootCF
			* CFrame.new(
				stemWidth * 0.5 + rightHLength,
				rightY + rightVHeight - (rightThickness * 0.5) + 0.35 * scale,
				0
			),
		cactusColor,
		Enum.Material.SmoothPlastic,
		Enum.PartType.Ball
	)

	-- Desert Blossom (Small vibrant flower atop crown)
	local blossomColor = palette.InteractableAccent
	makeFoliagePart(
		model,
		"DesertBlossom",
		Vector3.new(1.0 * scale, 0.6 * scale, 1.0 * scale),
		rootCF * CFrame.new(0, stemHeight + 1.1 * scale, 0),
		blossomColor,
		Enum.Material.Neon
	)

	return model
end

--------------------------------------------------------------------------------
-- 2. SMALL GROUND FLORA & CLUTTER
--------------------------------------------------------------------------------

-- Small Bush
-- Volumetric cluster of 4 chunky rounded foliage blobs. Non-colliding, no shadow.
-- CHANGED (Phase 2.4): options.SurfaceNormal slope conformity; options.Detail
-- = "lean" trims surrounding mounds 3->2.
function FoliageKit.createBush(cframe: CFrame?, paletteInput: (Palette | BiomeId)?, options: FoliageOptions?): Model
	local palette = resolvePalette(paletteInput)
	local scale = if options and options.Scale then options.Scale else 1
	local seed = if options and options.Seed then options.Seed else 77
	local variation = if options and options.Variation ~= nil then options.Variation else 1
	local bushColor = if options and options.ColorOverride then options.ColorOverride else palette.Foliage
	local lean = isLean(options)
	local rng = Random.new(seed)

	local model = Instance.new("Model")
	model.Name = "Bush"

	local baseCF = conformToSlope(cframe or CFrame.identity, getSurfaceNormal(options), MAX_SLOPE_TILT_DEG)
	local naturalYaw = CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
	local naturalTilt =
		CFrame.Angles(rng:NextNumber(-0.05, 0.05) * variation, 0, rng:NextNumber(-0.05, 0.05) * variation)
	local rootCF = baseCF * naturalYaw * naturalTilt

	-- Central mound
	local centerHeight = 2.2 * scale
	local centerPart = makeFoliagePart(
		model,
		"BushCenter",
		Vector3.new(3.4 * scale, centerHeight, 3.2 * scale),
		rootCF * CFrame.new(0, centerHeight * 0.5, 0),
		bushColor
	)
	model.PrimaryPart = centerPart

	-- Surrounding asymmetric mounds
	local puffOffsets = {
		{ size = Vector3.new(2.2, 1.6, 2.0), pos = Vector3.new(-1.3, 0.8, 0.4) },
		{ size = Vector3.new(2.4, 1.8, 2.2), pos = Vector3.new(1.2, 0.9, -0.3) },
		{ size = Vector3.new(1.9, 1.4, 1.9), pos = Vector3.new(0.2, 0.7, 1.1) },
	}

	-- Lean detail keeps only the first 2 mounds (part-budget headroom)
	local moundCount = if lean then 2 else #puffOffsets
	for i = 1, moundCount do
		local puff = puffOffsets[i]
		local pSize = puff.size * scale
		local pPos = (
			puff.pos
			+ Vector3.new(
				rng:NextNumber(-0.2, 0.2) * variation,
				rng:NextNumber(-0.1, 0.1) * variation,
				rng:NextNumber(-0.2, 0.2) * variation
			)
		) * scale

		local puffCF = rootCF
			* CFrame.new(pPos)
			* CFrame.Angles(rng:NextNumber(-0.08, 0.08), rng:NextNumber(0, math.pi * 2), rng:NextNumber(-0.08, 0.08))

		makeFoliagePart(model, "BushPuff_" .. i, pSize, puffCF, bushColor)
	end

	return model
end

-- Grass Clump
-- Asymmetric fan of 6 tapered blades with organic heights and yaws. Non-colliding.
-- CHANGED (Phase 2.4): options.SurfaceNormal slope conformity; options.Detail
-- = "lean" trims the fan 6->4 blades.
function FoliageKit.createGrassClump(
	cframe: CFrame?,
	paletteInput: (Palette | BiomeId)?,
	options: FoliageOptions?
): Model
	local palette = resolvePalette(paletteInput)
	local scale = if options and options.Scale then options.Scale else 1
	local seed = if options and options.Seed then options.Seed else 99
	local variation = if options and options.Variation ~= nil then options.Variation else 1
	local grassColor = if options and options.ColorOverride then options.ColorOverride else palette.Foliage
	local lean = isLean(options)
	local rng = Random.new(seed)

	local model = Instance.new("Model")
	model.Name = "GrassClump"

	local baseCF = conformToSlope(cframe or CFrame.identity, getSurfaceNormal(options), MAX_SLOPE_TILT_DEG)
	local naturalYaw = CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
	local rootCF = baseCF * naturalYaw

	local bladeAngles = {
		{ yaw = 15, tilt = 14, height = 2.8, width = 1.2 },
		{ yaw = 75, tilt = 20, height = 2.4, width = 1.1 },
		{ yaw = 145, tilt = 16, height = 3.1, width = 1.3 },
		{ yaw = 215, tilt = 22, height = 2.2, width = 1.0 },
		{ yaw = 285, tilt = 12, height = 2.6, width = 1.2 },
		{ yaw = 45, tilt = 6, height = 3.4, width = 1.2 }, -- Tall center blade
	}

	local primaryBlade: Part? = nil

	-- Lean detail keeps the 4 dominant blades (part-budget headroom)
	local bladeCount = if lean then 4 else #bladeAngles
	for i = 1, bladeCount do
		local b = bladeAngles[i]
		local bHeight = b.height * scale
		local bWidth = b.width * scale
		local bThickness = 0.35 * scale

		local bYaw = math.rad(b.yaw + rng:NextNumber(-8, 8) * variation)
		local bTilt = math.rad(b.tilt + rng:NextNumber(-4, 4) * variation)

		local bladeCF = rootCF
			* CFrame.Angles(0, bYaw, 0)
			* CFrame.Angles(bTilt, 0, 0)
			* CFrame.new(0, bHeight * 0.5, bWidth * 0.25)

		local blade =
			makeFoliageWedge(model, "GrassBlade_" .. i, Vector3.new(bThickness, bHeight, bWidth), bladeCF, grassColor)

		if i == 1 then
			primaryBlade = blade :: any
		end
	end

	model.PrimaryPart = primaryBlade
	return model
end

-- Shore Reeds
-- Slender vertical stalks with brown cattail heads, growing along coastal shallows. Non-colliding.
-- CHANGED (Phase 2.4): options.SurfaceNormal slope conformity; options.Detail
-- = "lean" trims stalks 7->5.
function FoliageKit.createShoreReeds(
	cframe: CFrame?,
	paletteInput: (Palette | BiomeId)?,
	options: FoliageOptions?
): Model
	local palette = resolvePalette(paletteInput)
	local scale = if options and options.Scale then options.Scale else 1
	local seed = if options and options.Seed then options.Seed else 123
	local variation = if options and options.Variation ~= nil then options.Variation else 1
	local reedColor = if options and options.ColorOverride then options.ColorOverride else palette.Foliage
	local lean = isLean(options)
	local rng = Random.new(seed)

	local model = Instance.new("Model")
	model.Name = "ShoreReeds"

	local baseCF = conformToSlope(cframe or CFrame.identity, getSurfaceNormal(options), MAX_SLOPE_TILT_DEG)
	local naturalYaw = CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
	local rootCF = baseCF * naturalYaw

	local reedCount = if lean then 5 else 7
	local primaryStalk: Part? = nil
	local cattailColor = palette.StructuresWood

	for i = 1, reedCount do
		local rDist = rng:NextNumber(0.3, 1.8) * scale
		local rAngle = rng:NextNumber(0, math.pi * 2)
		local stalkHeight = rng:NextNumber(4.2, 6.4) * scale
		local stalkThickness = 0.25 * scale

		local stalkOffset = Vector3.new(math.cos(rAngle) * rDist, 0, math.sin(rAngle) * rDist)
		local windTilt =
			CFrame.Angles(rng:NextNumber(-0.06, 0.06) * variation, 0, rng:NextNumber(-0.06, 0.06) * variation)
		local stalkCF = rootCF * CFrame.new(stalkOffset) * windTilt * CFrame.new(0, stalkHeight * 0.5, 0)

		local stalk = makeFoliagePart(
			model,
			"ReedStalk_" .. i,
			Vector3.new(stalkThickness, stalkHeight, stalkThickness),
			stalkCF,
			reedColor
		)

		if i == 1 then
			primaryStalk = stalk
		end

		-- Cattail heads on taller stalks
		if stalkHeight > 5.0 * scale then
			local headHeight = 1.3 * scale
			local headThickness = 0.55 * scale
			local headCF = stalkCF * CFrame.new(0, (stalkHeight * 0.5) - (headHeight * 0.5) - 0.2 * scale, 0)

			makeFoliagePart(
				model,
				"CattailHead_" .. i,
				Vector3.new(headThickness, headHeight, headThickness),
				headCF,
				cattailColor
			)
		end
	end

	model.PrimaryPart = primaryStalk
	return model
end

-- Fallen Blossom Patch
-- Delicate swirl of petal flakes lying flat on the terrain surface. Non-colliding.
-- CHANGED (Phase 2.4): options.SurfaceNormal slope conformity; options.Detail
-- = "lean" trims petals 9->5.
function FoliageKit.createFallenBlossomPatch(
	cframe: CFrame?,
	paletteInput: (Palette | BiomeId)?,
	options: FoliageOptions?
): Model
	local palette = resolvePalette(paletteInput)
	local scale = if options and options.Scale then options.Scale else 1
	local seed = if options and options.Seed then options.Seed else 555
	local blossomColor = if options and options.ColorOverride then options.ColorOverride else palette.Foliage
	local lean = isLean(options)
	local rng = Random.new(seed)

	local model = Instance.new("Model")
	model.Name = "FallenBlossomPatch"

	local baseCF = conformToSlope(cframe or CFrame.identity, getSurfaceNormal(options), MAX_SLOPE_TILT_DEG)
	local naturalYaw = CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
	local rootCF = baseCF * naturalYaw

	local petalCount = if lean then 5 else 9
	local primaryPetal: Part? = nil

	for i = 1, petalCount do
		local pDist = rng:NextNumber(0.4, 3.2) * scale
		local pAngle = rng:NextNumber(0, math.pi * 2)
		local pWidth = rng:NextNumber(0.7, 1.4) * scale
		local pLength = pWidth * rng:NextNumber(0.7, 1.1)

		local pPos = Vector3.new(math.cos(pAngle) * pDist, 0.025 + (i * 0.002), math.sin(pAngle) * pDist)
		local pRot = CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
		local petalCF = rootCF * CFrame.new(pPos) * pRot

		local petal =
			makeFoliagePart(model, "BlossomPetal_" .. i, Vector3.new(pWidth, 0.05, pLength), petalCF, blossomColor)

		if i == 1 then
			primaryPetal = petal
		end
	end

	model.PrimaryPart = primaryPetal
	return model
end

-- Pebble Cluster
-- Smooth rounded river or beach stones clustered in natural groups of 5. Non-colliding.
-- CHANGED (Phase 2.4): options.SurfaceNormal slope conformity; options.Detail
-- = "lean" trims stones 5->3.
function FoliageKit.createPebbleCluster(
	cframe: CFrame?,
	paletteInput: (Palette | BiomeId)?,
	options: FoliageOptions?
): Model
	local palette = resolvePalette(paletteInput)
	local scale = if options and options.Scale then options.Scale else 1
	local seed = if options and options.Seed then options.Seed else 888
	local stoneColor = if options and options.ColorOverride then options.ColorOverride else palette.PathRockTrim
	local lean = isLean(options)
	local rng = Random.new(seed)

	local model = Instance.new("Model")
	model.Name = "PebbleCluster"

	local baseCF = conformToSlope(cframe or CFrame.identity, getSurfaceNormal(options), MAX_SLOPE_TILT_DEG)
	local naturalYaw = CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
	local rootCF = baseCF * naturalYaw

	-- 5 pebbles: 1 large, 2 medium, 2 small
	local pebbleSpecs = {
		{ size = Vector3.new(1.8, 0.8, 1.5), pos = Vector3.new(0, 0.25, 0) },
		{ size = Vector3.new(1.3, 0.6, 1.1), pos = Vector3.new(1.1, 0.2, 0.3) },
		{ size = Vector3.new(1.1, 0.55, 1.0), pos = Vector3.new(-0.8, 0.18, -0.5) },
		{ size = Vector3.new(0.75, 0.4, 0.7), pos = Vector3.new(0.3, 0.14, -0.9) },
		{ size = Vector3.new(0.65, 0.35, 0.6), pos = Vector3.new(-1.0, 0.12, 0.7) },
	}

	local primaryStone: Part? = nil

	-- Lean detail keeps the 3 largest stones (part-budget headroom)
	local stoneCount = if lean then 3 else #pebbleSpecs
	for i = 1, stoneCount do
		local spec = pebbleSpecs[i]
		local pSize = spec.size * scale
		local pPos = spec.pos * scale
		local pRot = CFrame.Angles(rng:NextNumber(-0.1, 0.1), rng:NextNumber(0, math.pi * 2), rng:NextNumber(-0.1, 0.1))

		local stoneCF = rootCF * CFrame.new(pPos) * pRot
		local stone = makeFoliagePart(model, "Pebble_" .. i, pSize, stoneCF, stoneColor, Enum.Material.SmoothPlastic)

		if i == 1 then
			primaryStone = stone
		end
	end

	model.PrimaryPart = primaryStone
	return model
end

--------------------------------------------------------------------------------
-- 3. CLUSTER DISTRIBUTION (Spec §3 Environmental Dressing Pass / Phase 2.4)
--------------------------------------------------------------------------------
-- NEW (Phase 2.4): asymmetrical clusters of 3-5 members with randomized yaw
-- and per-member scale variation. Members are placed on an irregular polar
-- scatter (jittered angles, non-uniform radii) so no cluster ever reads as a
-- ring or grid. Each member is built by the underlying single-item factory
-- with a derived deterministic seed, so clusters stay reproducible and the
-- single-item factories' seeded Random behavior is unchanged.
--
-- Slope conformity: pass options.SurfaceNormal and EVERY member conforms
-- independently (upright on flat ground, clamped lean on rock tiers). No
-- raycasts, no physics, no .Touched (C-9).
--
-- Geometry reuse: clusters only compose the existing single-item factories
-- (or frozen PropsKit.createCrate) — no duplicated part idioms. Part counts:
--   Palm cluster  (5 members, full/lean): 130 /  95 parts
--   Bush cluster  (5 members):            20 /  15 parts
--   Crate cluster (5 members):            20 /  20 parts (frozen crate = 4)
-- Budget the whole archipelago with FoliageKit.estimateClusterParts and keep
-- the combined foliage total under FoliageKit.FOLIAGE_PART_BUDGET (3,000),
-- the foliage share of the spec's 12,000 whole-archipelago ceiling.

-- Static per-member part estimates used by estimateClusterParts.
local MEMBER_PART_ESTIMATES: { [ClusterVariant]: { full: number, lean: number } } = {
	Palm = { full = 26, lean = 19 }, -- 5 trunk + 3 coconut + 6 fronds x3 | 5 + 2 + 4 x3
	Bush = { full = 4, lean = 3 }, -- 1 center + 3 mounds | 1 + 2
	Crate = { full = 4, lean = 4 }, -- frozen PropsKit.createCrate (body + 3 trims)
}

-- Default member scatter radius (studs) per variant.
local DEFAULT_SPREAD: { [ClusterVariant]: number } = {
	Palm = 14,
	Bush = 7,
	Crate = 8,
}

-- Default deterministic seed per variant.
local DEFAULT_CLUSTER_SEED: { [ClusterVariant]: number } = {
	Palm = 4242,
	Bush = 777,
	Crate = 31337,
}

-- Builds the asymmetrical scatter offsets: a center member plus jittered,
-- non-uniform ring members (never a clean ring/grid). Deterministic per rng.
local function computeClusterOffsets(rng: Random, count: number, spread: number): { CFrame }
	local offsets = {}
	for i = 1, count do
		-- First member anchors the cluster; the rest scatter asymmetrically.
		local radius = if i == 1 then 0 else spread * rng:NextNumber(0.35, 1.0)
		local angle = (i - 1) * (math.pi * 2 / math.max(count - 1, 1)) + rng:NextNumber(-0.55, 0.55)
		local memberCF = CFrame.new(math.cos(angle) * radius, 0, math.sin(angle) * radius)
			* CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
		table.insert(offsets, memberCF)
	end
	return offsets
end

-- Shared cluster assembler. Resolves count (seeded 3-5 when unspecified),
-- clamps to [3, 5] per spec, then delegates member construction to
-- `buildMember(memberCF, memberOptions) -> Model`.
local function buildCluster(
	variant: ClusterVariant,
	anchorCFrame: CFrame?,
	options: ClusterOptions?,
	buildMember: (CFrame, FoliageOptions) -> Model
): Model
	local seed = if options and options.Seed then options.Seed else DEFAULT_CLUSTER_SEED[variant]
	local scale = if options and options.Scale then options.Scale else 1
	local variation = if options and options.Variation ~= nil then options.Variation else 1
	local spread = if options and options.Spread then options.Spread else DEFAULT_SPREAD[variant]
	local surfaceNormal = getSurfaceNormal(options)
	local detail = if options and options.Detail then options.Detail else "full"

	local rng = Random.new(seed)
	-- Spec: asymmetrical clusters of 3-5. Unspecified count rolls a seeded
	-- 3-5; explicit counts are clamped into the same band.
	local count = math.clamp(if options and options.Count then options.Count else rng:NextInteger(3, 5), 3, 5)

	local model = Instance.new("Model")
	model.Name = variant .. "Cluster"

	local offsets = computeClusterOffsets(rng, count, spread)
	local primaryPart: BasePart? = nil

	for i, offset in ipairs(offsets) do
		-- Per-member deterministic seed derived from the cluster seed.
		local memberOptions: FoliageOptions = {
			Seed = seed + i * 17,
			Scale = scale * rng:NextNumber(0.82, 1.22),
			Variation = variation,
			SurfaceNormal = surfaceNormal,
			Detail = detail,
		}
		if options and options.ColorOverride then
			memberOptions.ColorOverride = options.ColorOverride
		end

		local member = buildMember((anchorCFrame or CFrame.identity) * offset, memberOptions)
		member.Parent = model

		if i == 1 and member.PrimaryPart then
			primaryPart = member.PrimaryPart
		end
	end

	model.PrimaryPart = primaryPart
	return model
end

-- Palm Cluster (NEW, Phase 2.4)
-- 3-5 chunky palm trees in an asymmetrical scatter, randomized yaw and
-- per-member scale (0.82x-1.22x of options.Scale). Deterministic via
-- options.Seed (default 4242). Members slope-conform via options.SurfaceNormal.
function FoliageKit.createPalmCluster(
	anchorCFrame: CFrame?,
	paletteInput: (Palette | BiomeId)?,
	options: ClusterOptions?
): Model
	return buildCluster("Palm", anchorCFrame, options, function(memberCF, memberOptions)
		return FoliageKit.createPalmTree(memberCF, paletteInput, memberOptions)
	end)
end

-- Bush Cluster (NEW, Phase 2.4)
-- 3-5 small bushes in a tight asymmetrical scatter, randomized yaw and
-- per-member scale (0.82x-1.22x). Deterministic via options.Seed (default 777).
function FoliageKit.createBushCluster(
	anchorCFrame: CFrame?,
	paletteInput: (Palette | BiomeId)?,
	options: ClusterOptions?
): Model
	return buildCluster("Bush", anchorCFrame, options, function(memberCF, memberOptions)
		return FoliageKit.createBush(memberCF, paletteInput, memberOptions)
	end)
end

-- Decorative Crate Cluster (NEW, Phase 2.4)
-- 3-5 dressing crates in an asymmetrical scatter with randomized yaw and
-- size variation (2.3-3.3 studs x options.Scale). Consumes the FROZEN
-- PropsKit.createCrate read-only. Because these crates are decorative
-- dressing (Spec §3), options.NonCollidable defaults to TRUE: every crate
-- part gets CanCollide/CanTouch/CanQuery = false and CastShadow = false so
-- boats and cameras never snag. Pass NonCollidable = false to keep the
-- crate's frozen solid-prop behavior. Seed default 31337.
function FoliageKit.createCrateCluster(
	anchorCFrame: CFrame?,
	paletteInput: (Palette | BiomeId)?,
	options: ClusterOptions?
): Model
	local nonCollidable = if options and options.NonCollidable ~= nil then options.NonCollidable else true

	return buildCluster("Crate", anchorCFrame, options, function(memberCF, memberOptions)
		-- PropsKit is frozen; crate sizes vary per member via a derived seed
		-- (deterministic — never math.random, which would break reproducibility).
		local memberRng = Random.new(memberOptions.Seed or 0)
		local sizeStuds = memberRng:NextNumber(2.3, 3.3)
		local crateSize = Vector3.new(sizeStuds, sizeStuds, sizeStuds)
		local crateScale = if memberOptions.Scale then memberOptions.Scale else 1
		-- Slope conformity: the frozen crate factory places parts world-upright,
		-- so we conform the placement CFrame here instead (clamped lean).
		local crateCF = conformToSlope(memberCF, getSurfaceNormal(options), MAX_SLOPE_TILT_DEG)
		local crate = PropsKit.createCrate(crateCF, resolvePalette(paletteInput), crateSize * crateScale)

		if nonCollidable then
			for _, desc in crate:GetDescendants() do
				if desc:IsA("BasePart") then
					desc.CanCollide = false
					desc.CanTouch = false
					desc.CanQuery = false
					desc.CastShadow = false
				end
			end
		end
		return crate
	end)
end

-- Generic dispatcher (NEW, Phase 2.4) so builder loops can iterate variants.
-- Equivalent to calling the matching create<Palm|Bush|Crate>Cluster.
function FoliageKit.createFoliageCluster(
	variant: ClusterVariant,
	anchorCFrame: CFrame?,
	paletteInput: (Palette | BiomeId)?,
	options: ClusterOptions?
): Model
	if variant == "Palm" then
		return FoliageKit.createPalmCluster(anchorCFrame, paletteInput, options)
	elseif variant == "Bush" then
		return FoliageKit.createBushCluster(anchorCFrame, paletteInput, options)
	elseif variant == "Crate" then
		return FoliageKit.createCrateCluster(anchorCFrame, paletteInput, options)
	end
	error("FoliageKit.createFoliageCluster: unknown cluster variant '" .. tostring(variant) .. "'", 2)
end

-- Part-budget estimator (NEW, Phase 2.4). Returns the estimated part count
-- for one cluster. count nil = worst case 5 members; detail nil = "full".
-- Builders should sum these (plus all other kit outputs) and assert the
-- combined foliage total stays under FoliageKit.FOLIAGE_PART_BUDGET = 3,000,
-- the foliage share of the spec's 12,000 whole-archipelago ceiling.
function FoliageKit.estimateClusterParts(variant: ClusterVariant, count: number?, detail: DetailLevel?): number
	local perMember = MEMBER_PART_ESTIMATES[variant]
	local memberCount = math.clamp(if count then count else 5, 3, 5)
	local lean = (detail or "full") == "lean"
	return memberCount * (if lean then perMember.lean else perMember.full)
end

local function positionModel(inst: Instance, targetCF: CFrame)
	local ok = pcall(function()
		(inst :: any):PivotTo(targetCF)
	end)
	if not ok then
		if inst:IsA("BasePart") then
			inst.CFrame = targetCF
		elseif inst:IsA("Model") then
			local primary = (inst :: any).PrimaryPart
			local baseCF = if primary then primary.CFrame else targetCF
			local delta = targetCF * baseCF:Inverse()
			for _, desc in inst:GetDescendants() do
				if desc:IsA("BasePart") then
					desc.CFrame = delta * desc.CFrame
				end
			end
		end
	end
end

-- Instanced Mesh Scatter (SPEC-CHERRY-LAGOON-REFRESH §4)
-- Populates island models with instanced prototype clones at specified coordinates.
function FoliageKit.scatterInstancedMeshes(options: ScatterInstancedOptions): Folder
	local folder = Instance.new("Folder")
	folder.Name = "InstancedFoliage"
	folder.Parent = options.Parent

	if not options.AssetFolder or not options.Prototypes or #options.Prototypes == 0 or not options.Points then
		return folder
	end

	local rng = Random.new(options.Seed or 13302320)
	local totalWeight = 0
	for _, proto in options.Prototypes do
		totalWeight += proto.weight
	end
	if totalWeight <= 0 then
		totalWeight = 1
	end

	for _, pt in options.Points do
		local roll = rng:NextNumber(0, totalWeight)
		local chosen = options.Prototypes[1]
		local accum = 0
		for _, proto in options.Prototypes do
			accum += proto.weight
			if roll <= accum then
				chosen = proto
				break
			end
		end

		local protoInstance = options.AssetFolder:FindFirstChild(chosen.name)
		if protoInstance then
			local clone = protoInstance:Clone()
			for _, desc in clone:GetDescendants() do
				if desc:IsA("BasePart") then
					desc.CanCollide = false
					desc.CanTouch = false
					desc.CanQuery = false
					desc.CastShadow = false
					desc.Anchored = true
				end
			end
			if clone:IsA("BasePart") then
				clone.CanCollide = false
				clone.CanTouch = false
				clone.CanQuery = false
				clone.CastShadow = false
				clone.Anchored = true
			end

			local scale = rng:NextNumber(chosen.minScale, chosen.maxScale)
			pcall(function()
				(clone :: any):ScaleTo(scale)
			end)

			local yaw = rng:NextNumber(0, 2 * math.pi)
			local yawCF = CFrame.Angles(0, yaw, 0)
			local alignCF = CFrame.identity

			if pt.normal and pt.normal.Magnitude > 0.1 then
				local normal = pt.normal.Unit
				local up = Vector3.new(0, 1, 0)
				local axis = up:Cross(normal)
				if axis.Magnitude > 1e-4 then
					local angle = math.acos(math.clamp(up:Dot(normal), -1, 1))
					local clampedAngle = math.clamp(angle, -math.rad(25), math.rad(25))
					alignCF = CFrame.fromAxisAngle(axis.Unit, clampedAngle)
				end
			end

			local finalCF = CFrame.new(pt.position) * alignCF * yawCF
			positionModel(clone, finalCF)
			clone.Parent = folder
		end
	end

	return folder
end

--------------------------------------------------------------------------------
-- Aliases for flexible API consumption
--------------------------------------------------------------------------------

FoliageKit.createChunkyPalmTree = FoliageKit.createPalmTree
FoliageKit.createBlossomTree = FoliageKit.createCherryBlossomTree
FoliageKit.createJungleCanopyTree = FoliageKit.createJungleTree
FoliageKit.createCharredTree = FoliageKit.createBurntTree
FoliageKit.createCharredBurntTree = FoliageKit.createBurntTree
FoliageKit.createDesertCactus = FoliageKit.createCactus
FoliageKit.createSmallBush = FoliageKit.createBush
FoliageKit.createReeds = FoliageKit.createShoreReeds
FoliageKit.createPetalPatch = FoliageKit.createFallenBlossomPatch
-- Cluster aliases (Phase 2.4)
FoliageKit.createTreeCluster = FoliageKit.createPalmCluster
FoliageKit.createPalmGroup = FoliageKit.createPalmCluster
FoliageKit.createBushGroup = FoliageKit.createBushCluster
FoliageKit.createCrateGroup = FoliageKit.createCrateCluster

return FoliageKit
