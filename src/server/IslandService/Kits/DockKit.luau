--!strict
-- DockKit.luau
-- Standardized 16-stud wide modular wooden pier system for Kraken Seas.
-- SPEC-ARCHIPELAGO-MODERNIZATION §3 / Phase 2.2 refined API (Claim C-22):
-- - Elongated multi-berth wooden piers scaled for the enlarged islands and
--   deep harbor pockets (defaults below; per-call overrides stay optional)
-- - Enum.SurfaceType.Studs on dock planks, pier stairs and gangways
--   (beaches and natural rock stay smooth per spec §3 Tactile Accent Detailing)
-- - Deep water pocket allowances: berth spacing is floored at MIN_BERTH_SPACING
--   (16 studs) so every alongside berth aligns with a >= 16-stud dredged pocket
--   (WATER_POCKETS data itself lives in ArchipelagoBuilder; this kit only stays
--   compatible with it). Piling depth defaults deep enough to seat in a
--   16-stud dredged berth with margin.
-- - Mooring cleats as small non-structural detail fixtures
--   (CanCollide=false so characters never snag on them, CanTouch=false,
--   CanQuery=false, CastShadow=false)
-- - Heavy mooring bollards with named 'MooringNode' attachments for boat docking
-- - Hanging lanterns with warm PointLight illumination
-- - Variants: SimpleFlat and MultiLevel (water-level boarding steps + climbable ladder)
-- - All parts Anchored=true; no .Touched connections anywhere (C-9 standard)
--
-- Exported API (all signatures backward-compatible; new options are optional):
--   DockKit.createPier(cframe: CFrame, options: PierOptions?): Model
--   DockKit.createSimpleFlatPier(cframe: CFrame, options: PierOptions?): Model
--   DockKit.createMultiLevelPier(cframe: CFrame, options: PierOptions?): Model
--   DockKit.createBollard(cframe: CFrame, customPalette: Palette?): Model
--   DockKit.createLanternPost(cframe: CFrame, customPalette: Palette?): Model
--   DockKit.createMooringCleat(cframe: CFrame, customPalette: Palette?): Model   (NEW)
--   DockKit.createGangway(cframe: CFrame, options: GangwayOptions?): Model       (NEW)
--
-- PierOptions (all keys optional):
--   variant        "SimpleFlat" | "MultiLevel" (createPier only; default "SimpleFlat")
--   length         overall pier length; defaults elongated: 96 (flat) / 104 (multi)
--   width          deck width; default 16
--   height         deck height above the anchor ground plane; default 4 (flat) / 5 (multi)
--                  (keep dock aprons low, Y <= 10, per spec §3 sightline law)
--   pilingDepth    piling reach below the anchor plane; default 24 — seats pilings
--                  through a 16-stud dredged pocket plus ~8 studs of margin
--   berthCount     alongside mooring berths per pier; default 2
--   berthSpacing   berth center-to-center spacing; default 20, clamped >= 16 so
--                  berths always match a >= 16-stud dredged water pocket
--   gangway        attach a studded shore gangway at the landward end; default true
--   lanternCount   lantern posts along the pier; default 2 (now honored — was
--                  previously declared but silently ignored)
--   bollardCount   mooring bollards along the pier; default 3 (now honored)
--   palette        Palette (Color3 or BrickColor flavored)

local DockKit = {}

export type PierVariant = "SimpleFlat" | "MultiLevel"

export type BrickColorPalette = {
	Ground: BrickColor,
	PathRockTrim: BrickColor,
	StructuresWood: BrickColor,
	Foliage: BrickColor,
	InteractableAccent: BrickColor,
	NeonElement: BrickColor,
}

export type Color3Palette = {
	Ground: Color3,
	PathRockTrim: Color3,
	StructuresWood: Color3,
	Foliage: Color3,
	InteractableAccent: Color3,
	NeonElement: Color3,
}

export type Palette = BrickColorPalette | Color3Palette

export type PierOptions = {
	variant: PierVariant?,
	length: number?,
	width: number?,
	height: number?,
	pilingDepth: number?,
	palette: Palette?,
	lanternCount: number?,
	bollardCount: number?,
	berthCount: number?,
	berthSpacing: number?,
	gangway: boolean?,
}

export type GangwayOptions = {
	width: number?,
	rise: number?,
	run: number?,
	treadCount: number?,
	palette: Palette?,
}

-- Deep harbor pocket allowances (spec Phase 2.2): dredged berths are >= 16 studs,
-- so alongside berth spacing must never be narrower than one dredged pocket.
local MIN_BERTH_SPACING = 16
local DEFAULT_BERTH_SPACING = 20
-- Piling depth that seats through a 16-stud dredged pocket with ~8 studs of margin.
local DEFAULT_PILING_DEPTH = 24

local DEFAULT_PALETTE: BrickColorPalette = {
	Ground = BrickColor.new("Shamrock"),
	PathRockTrim = BrickColor.new("Light brick yellow"),
	StructuresWood = BrickColor.new("Reddish brown"),
	Foliage = BrickColor.new("Sea green"),
	InteractableAccent = BrickColor.new("Bright blue"),
	NeonElement = BrickColor.new("Toothpaste"),
}

local function toBrickColors(p: any): BrickColorPalette
	return {
		Ground = if typeof(p.Ground) == "BrickColor" then p.Ground else BrickColor.new(p.Ground),
		PathRockTrim = if typeof(p.PathRockTrim) == "BrickColor"
			then p.PathRockTrim
			else BrickColor.new(p.PathRockTrim),
		StructuresWood = if typeof(p.StructuresWood) == "BrickColor"
			then p.StructuresWood
			else BrickColor.new(p.StructuresWood),
		Foliage = if typeof(p.Foliage) == "BrickColor" then p.Foliage else BrickColor.new(p.Foliage),
		InteractableAccent = if typeof(p.InteractableAccent) == "BrickColor"
			then p.InteractableAccent
			else BrickColor.new(p.InteractableAccent),
		NeonElement = if typeof(p.NeonElement) == "BrickColor" then p.NeonElement else BrickColor.new(p.NeonElement),
	}
end

local function getActivePalette(customPalette: Palette?): BrickColorPalette
	if customPalette then
		if typeof(customPalette) == "table" and (customPalette :: any).StructuresWood then
			return toBrickColors(customPalette)
		end
	end

	local success, PalettesModule = pcall(function()
		return require(script.Parent.Palettes)
	end)
	if success and type(PalettesModule) == "table" then
		if PalettesModule.toBrickColors and PalettesModule.HarborBay then
			return PalettesModule.toBrickColors(PalettesModule.HarborBay)
		end
		local p = PalettesModule.HarborBay
			or (PalettesModule.Palettes and PalettesModule.Palettes.HarborBay)
			or (PalettesModule.get and PalettesModule.get("HarborBay"))
		if p then
			return toBrickColors(p)
		end
	end

	return DEFAULT_PALETTE
end

-- Sets part color regardless of whether a Color3 or BrickColor is supplied
local function applyColor(part: BasePart, color: any)
	if typeof(color) == "Color3" then
		part.Color = color
	elseif typeof(color) == "BrickColor" then
		part.BrickColor = color
	end
end

-- Creates an anchored part with standardized surfaces and collision flags
local function createPart(
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: any,
	material: Enum.Material?,
	isDecorative: boolean?,
	hasStuds: boolean?
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	applyColor(part, color)
	part.Material = material or Enum.Material.WoodPlanks
	part.Anchored = true

	if hasStuds then
		part.TopSurface = Enum.SurfaceType.Studs
	else
		part.TopSurface = Enum.SurfaceType.Smooth
	end
	part.BottomSurface = Enum.SurfaceType.Smooth

	if isDecorative then
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = false
		part.CastShadow = false
	else
		part.CanCollide = true
		part.CanTouch = false -- C-9 project standard: zero touched consumers on builder parts
		part.CanQuery = true
		part.CastShadow = true
	end

	return part
end

-- Creates a named 'MooringNode' attachment (boat docking alignment point)
local function createMooringNode(parent: Instance, localCFrame: CFrame?): Attachment
	local mooringNode = Instance.new("Attachment")
	mooringNode.Name = "MooringNode"
	mooringNode.CFrame = localCFrame or CFrame.new(0, 1.5, 0)
	mooringNode.Parent = parent
	return mooringNode
end

-- Computes symmetric berth center Z offsets for a multi-berth pier. Berth
-- spacing is floored at MIN_BERTH_SPACING so every berth is wide enough to
-- sit over a >= 16-stud dredged water pocket, and the berth count is trimmed
-- so berths never run off the ends of the deck.
local function getBerthOffsets(berthCount: number, pierLength: number, spacing: number): { number }
	local effectiveSpacing = math.max(spacing, MIN_BERTH_SPACING)
	local maxBerths = math.max(1, math.floor((pierLength - 8) / effectiveSpacing))
	local count = math.max(1, math.min(berthCount, maxBerths))
	local offsets = {}
	for i = 1, count do
		table.insert(offsets, (i - (count + 1) / 2) * effectiveSpacing)
	end
	return offsets
end

-- Creates a heavy mooring bollard with cross-pin and named MooringNode attachment
function DockKit.createBollard(cframe: CFrame, customPalette: Palette?): Model
	local palette = getActivePalette(customPalette)
	local model = Instance.new("Model")
	model.Name = "Bollard"

	-- Bollard base rim
	local base = createPart(
		"BollardBase",
		Vector3.new(2.2, 0.4, 2.2),
		cframe * CFrame.new(0, 0.2, 0),
		palette.PathRockTrim,
		Enum.Material.WoodPlanks,
		false,
		false
	)
	base.Parent = model
	model.PrimaryPart = base

	-- Main post
	local post = createPart(
		"BollardPost",
		Vector3.new(1.4, 2.2, 1.4),
		cframe * CFrame.new(0, 1.3, 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		false
	)
	post.Parent = model

	-- Cross-pin (horizontal mooring cleat pin)
	local crossPin = createPart(
		"CrossPin",
		Vector3.new(2.6, 0.5, 0.6),
		cframe * CFrame.new(0, 1.7, 0),
		palette.PathRockTrim,
		Enum.Material.WoodPlanks,
		false,
		false
	)
	crossPin.Parent = model

	-- Cap
	local cap = createPart(
		"BollardCap",
		Vector3.new(1.8, 0.4, 1.8),
		cframe * CFrame.new(0, 2.5, 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		false
	)
	cap.Parent = model

	-- Named MooringNode attachment for boat docking alignment
	createMooringNode(post)

	return model
end

-- NEW (spec Phase 2.2): Creates a small mooring cleat as a non-structural pier
-- detail fixture. Purely a detail part: CanCollide=false (low profile, so
-- characters never snag on it while walking the pier), CanTouch=false,
-- CanQuery=false, CastShadow=false. Carries a MooringNode attachment so boat
-- mooring logic can treat cleats and bollards uniformly.
function DockKit.createMooringCleat(cframe: CFrame, customPalette: Palette?): Model
	local palette = getActivePalette(customPalette)
	local model = Instance.new("Model")
	model.Name = "MooringCleat"

	-- Flat base plate lying on the deck
	local base = createPart(
		"CleatBase",
		Vector3.new(1.6, 0.3, 0.8),
		cframe * CFrame.new(0, 0.15, 0),
		palette.PathRockTrim,
		Enum.Material.WoodPlanks,
		true, -- decorative detail fixture
		false
	)
	base.Parent = model
	model.PrimaryPart = base

	-- Twin mooring horns
	for side = -1, 1, 2 do
		local horn = createPart(
			"CleatHorn",
			Vector3.new(0.35, 0.7, 0.35),
			cframe * CFrame.new(side * 0.55, 0.5, 0) * CFrame.Angles(0, 0, side * math.rad(10)),
			palette.PathRockTrim,
			Enum.Material.WoodPlanks,
			true,
			false
		)
		horn.Parent = model
	end

	createMooringNode(base, CFrame.new(0, 0.6, 0))

	return model
end

-- Creates a hanging lantern post with warm PointLight illumination
function DockKit.createLanternPost(cframe: CFrame, customPalette: Palette?): Model
	local palette = getActivePalette(customPalette)
	local model = Instance.new("Model")
	model.Name = "PierLanternPost"

	-- Main vertical timber post
	local post = createPart(
		"Post",
		Vector3.new(1, 10, 1),
		cframe * CFrame.new(0, 5, 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		false
	)
	post.Parent = model
	model.PrimaryPart = post

	-- Overhanging arm
	local arm = createPart(
		"Arm",
		Vector3.new(0.8, 0.8, 3.2),
		cframe * CFrame.new(0, 9.6, -1.2),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		true,
		false
	)
	arm.Parent = model

	-- Angled brace
	local brace = createPart(
		"Brace",
		Vector3.new(0.6, 2.4, 0.6),
		cframe * CFrame.new(0, 8.4, -0.6) * CFrame.Angles(math.rad(45), 0, 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		true,
		false
	)
	brace.Parent = model

	-- Lantern cage housing
	local lanternHousing = createPart(
		"LanternHousing",
		Vector3.new(1.4, 1.6, 1.4),
		cframe * CFrame.new(0, 8.4, -2.6),
		palette.PathRockTrim,
		Enum.Material.Metal,
		true,
		false
	)
	lanternHousing.Parent = model

	-- Glowing core
	local core = Instance.new("Part")
	core.Name = "LanternCore"
	core.Size = Vector3.new(0.8, 1.0, 0.8)
	core.CFrame = cframe * CFrame.new(0, 8.4, -2.6)
	applyColor(core, palette.NeonElement)
	core.Material = Enum.Material.Neon
	core.Anchored = true
	core.CanCollide = false
	core.CanTouch = false
	core.CanQuery = false
	core.CastShadow = false
	core.TopSurface = Enum.SurfaceType.Smooth
	core.BottomSurface = Enum.SurfaceType.Smooth
	core.Parent = model

	-- Warm PointLight (bright interaction / path wayfinding)
	local light = Instance.new("PointLight")
	light.Name = "LanternLight"
	light.Color = Color3.fromRGB(255, 205, 120)
	light.Brightness = 2
	light.Range = 22
	light.Shadows = false
	light.Parent = core

	return model
end

-- NEW (spec Phase 2.2): Creates a studded shore gangway (pier stairs) descending
-- from a pier deck edge toward the shoreline. `cframe` anchors the gangway at the
-- deck edge at deck-top height; treads step down toward local -Z (the landward
-- side). Stud surfaces per spec §3 Tactile Accent Detailing — pier stairs and
-- gangways are studded while beaches and natural rock stay smooth.
function DockKit.createGangway(cframe: CFrame, options: GangwayOptions?): Model
	local opts = options or {}
	local palette = getActivePalette(opts.palette)
	local width = opts.width or 8
	local rise = opts.rise or 6
	local run = opts.run or 12
	local treadCount = math.max(2, opts.treadCount or 5)

	local model = Instance.new("Model")
	model.Name = "PierGangway"

	local treadDepth = run / treadCount
	local treadRise = rise / treadCount

	-- Studded treads stepping down from deck level (0) to shore ground (-rise)
	for i = 1, treadCount do
		local tread = createPart(
			string.format("GangwayTread_%d", i),
			Vector3.new(width, treadRise + 0.2, treadDepth),
			cframe * CFrame.new(0, -rise + (i - 0.5) * treadRise, -run + (i - 0.5) * treadDepth),
			palette.StructuresWood,
			Enum.Material.WoodPlanks,
			false,
			true -- Stud surface on gangway treads
		)
		tread.Parent = model
		if i == 1 then
			model.PrimaryPart = tread
		end
	end

	-- Side stringers tilted to match the slope (smooth, structural)
	local slopeAngle = -math.atan(rise / run)
	local stringerLength = math.sqrt(run * run + rise * rise)
	for side = -1, 1, 2 do
		local stringer = createPart(
			"GangwayStringer",
			Vector3.new(0.8, 1.0, stringerLength),
			cframe * CFrame.new(side * (width / 2 - 0.4), -rise / 2, -run / 2) * CFrame.Angles(slopeAngle, 0, 0),
			palette.StructuresWood,
			Enum.Material.WoodPlanks,
			false,
			false
		)
		stringer.Parent = model
	end

	return model
end

-- Helper to create a single wooden piling
local function createPiling(cframe: CFrame, pilingHeight: number, palette: BrickColorPalette): Part
	local piling = createPart(
		"Piling",
		Vector3.new(2, pilingHeight, 2),
		cframe * CFrame.new(0, -pilingHeight / 2 + 1.2, 0),
		palette.StructuresWood,
		Enum.Material.Wood,
		false,
		false
	)
	return piling
end

-- Creates a SimpleFlat pier variant: an elongated multi-berth studded pier.
function DockKit.createSimpleFlatPier(cframe: CFrame, options: PierOptions?): Model
	local opts = options or {}
	local palette = getActivePalette(opts.palette)
	local length = opts.length or 96
	local width = opts.width or 16
	local height = opts.height or 4
	-- Deep pocket allowance: default piling reach seats through a 16-stud dredged berth.
	local pilingDepth = opts.pilingDepth or DEFAULT_PILING_DEPTH
	local berthCount = math.max(1, opts.berthCount or 2)
	local berthSpacing = math.max(opts.berthSpacing or DEFAULT_BERTH_SPACING, MIN_BERTH_SPACING)
	local lanternCount = math.max(0, opts.lanternCount or 2)
	local bollardCount = math.max(1, opts.bollardCount or 3)

	local model = Instance.new("Model")
	model.Name = "Dock_SimpleFlat"

	-- 1. Main Deck with Stud Surface (dock planks per spec §3)
	local deckCFrame = cframe * CFrame.new(0, height, 0)
	local deck = createPart(
		"PierDeck",
		Vector3.new(width, 1.2, length),
		deckCFrame,
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true -- TopSurface = Enum.SurfaceType.Studs
	)
	deck.Parent = model
	model.PrimaryPart = deck

	-- 2. Raised Edge Curbs (along left and right edges)
	local leftCurb = createPart(
		"LeftCurb",
		Vector3.new(0.8, 0.6, length),
		deckCFrame * CFrame.new(-width / 2 + 0.4, 0.8, 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	leftCurb.Parent = model

	local rightCurb = createPart(
		"RightCurb",
		Vector3.new(0.8, 0.6, length),
		deckCFrame * CFrame.new(width / 2 - 0.4, 0.8, 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	rightCurb.Parent = model

	-- 3. Under-deck Longitudinal Stringers
	local leftStringer = createPart(
		"LeftStringer",
		Vector3.new(1.2, 1.2, length),
		deckCFrame * CFrame.new(-width / 2 + 1.2, -1.0, 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		false
	)
	leftStringer.Parent = model

	local rightStringer = createPart(
		"RightStringer",
		Vector3.new(1.2, 1.2, length),
		deckCFrame * CFrame.new(width / 2 - 1.2, -1.0, 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		false
	)
	rightStringer.Parent = model

	-- 4. Pilings & Cross-Bracing along length (every 16 studs, deep enough for
	--    dredged water pockets)
	local pilingTotalHeight = pilingDepth + height
	local stepZ = 16
	local startZ = -length / 2 + 4
	local endZ = length / 2 - 4

	for z = startZ, endZ, stepZ do
		-- Left piling
		local leftPiling = createPiling(deckCFrame * CFrame.new(-width / 2 + 1.0, 0, z), pilingTotalHeight, palette)
		leftPiling.Parent = model

		-- Right piling
		local rightPiling = createPiling(deckCFrame * CFrame.new(width / 2 - 1.0, 0, z), pilingTotalHeight, palette)
		rightPiling.Parent = model

		-- Under-deck transverse beam
		local crossBeam = createPart(
			"CrossBeam",
			Vector3.new(width - 2, 1.0, 1.2),
			deckCFrame * CFrame.new(0, -1.0, z),
			palette.StructuresWood,
			Enum.Material.WoodPlanks,
			false,
			false
		)
		crossBeam.Parent = model

		-- Diagonal sway brace (decorative)
		local brace = createPart(
			"SwayBrace",
			Vector3.new(width - 4, 0.6, 0.6),
			deckCFrame * CFrame.new(0, -3.0, z) * CFrame.Angles(0, 0, math.rad(12)),
			palette.StructuresWood,
			Enum.Material.WoodPlanks,
			true,
			false
		)
		brace.Parent = model
	end

	-- 5. Mooring Berths (multi-berth layout: cleat pairs on both flanks plus a
	--    berth MooringNode at each deck edge, spaced to sit over >= 16-stud
	--    dredged water pockets)
	local berthOffsets = getBerthOffsets(berthCount, length, berthSpacing)
	for _, berthZ in berthOffsets do
		for side = -1, 1, 2 do
			local cleat =
				DockKit.createMooringCleat(deckCFrame * CFrame.new(side * (width / 2 - 1.0), 0.6, berthZ), palette)
			cleat.Parent = model

			createMooringNode(deck, CFrame.new(side * (width / 2), 0.6, berthZ))
		end
	end

	-- 6. Bollards with MooringNodes distributed along the pier (honors bollardCount)
	for i = 1, bollardCount do
		local t = (bollardCount == 1) and 0.5 or (i - 1) / (bollardCount - 1)
		local z = (length / 2 - 4) - t * (length - 8)
		local side = if i % 2 == 1 then -1 else 1
		local bollard = DockKit.createBollard(deckCFrame * CFrame.new(side * (width / 2 - 1.2), 0.6, z), palette)
		bollard.Parent = model
	end

	-- 7. Hanging Lanterns (warm welcoming light distributed along the pier; honors lanternCount)
	for i = 1, lanternCount do
		local t = (lanternCount == 1) and 0.5 or (i - 1) / (lanternCount - 1)
		local z = (-length / 2 + 4) + t * (length - 12)
		local side = if i % 2 == 1 then -1 else 1
		local yaw = if side == -1 then math.rad(-90) else math.rad(90)
		local lantern = DockKit.createLanternPost(
			deckCFrame * CFrame.new(side * (width / 2 - 0.8), 0.6, z) * CFrame.Angles(0, yaw, 0),
			palette
		)
		lantern.Parent = model
	end

	-- 8. Studded Shore Gangway (pier stairs at the landward end; spec §3 studs law)
	if opts.gangway ~= false then
		local gangway = DockKit.createGangway(deckCFrame * CFrame.new(0, 0.6, -length / 2), {
			width = 8,
			rise = height + 0.6,
			run = 12,
			palette = palette,
		})
		gangway.Parent = model
	end

	-- 9. Named primary 'MooringNode' attachment directly on the pier deck seaward edge
	createMooringNode(deck, CFrame.new(0, 0.6, length / 2))

	return model
end

-- Creates a MultiLevel pier variant featuring water-level boarding steps,
-- a climbable ladder, and multi-berth mooring cleats on the boarding deck
function DockKit.createMultiLevelPier(cframe: CFrame, options: PierOptions?): Model
	local opts = options or {}
	local palette = getActivePalette(opts.palette)
	local length = opts.length or 104
	local width = opts.width or 16
	local height = opts.height or 5
	-- Deep pocket allowance: default piling reach seats through a 16-stud dredged berth.
	local pilingDepth = opts.pilingDepth or DEFAULT_PILING_DEPTH
	local berthCount = math.max(1, opts.berthCount or 2)
	local berthSpacing = math.max(opts.berthSpacing or DEFAULT_BERTH_SPACING, MIN_BERTH_SPACING)
	local lanternCount = math.max(0, opts.lanternCount or 2)
	local bollardCount = math.max(1, opts.bollardCount or 3)

	local model = Instance.new("Model")
	model.Name = "Dock_MultiLevel"

	local upperLength = math.floor(length * 0.6)
	local lowerLength = length - upperLength
	local lowerDeckHeight = 1.4 -- Just above water line for effortless boat boarding

	-- 1. Upper Main Deck (16 studs wide)
	local upperCFrame = cframe * CFrame.new(0, height, -lowerLength / 2)
	local upperDeck = createPart(
		"UpperDeck",
		Vector3.new(width, 1.2, upperLength),
		upperCFrame,
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true -- Stud surface
	)
	upperDeck.Parent = model
	model.PrimaryPart = upperDeck

	-- Upper deck side curbs
	local upperLeftCurb = createPart(
		"UpperLeftCurb",
		Vector3.new(0.8, 0.6, upperLength),
		upperCFrame * CFrame.new(-width / 2 + 0.4, 0.8, 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	upperLeftCurb.Parent = model

	local upperRightCurb = createPart(
		"UpperRightCurb",
		Vector3.new(0.8, 0.6, upperLength),
		upperCFrame * CFrame.new(width / 2 - 0.4, 0.8, 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	upperRightCurb.Parent = model

	-- 2. Lower Boarding Platform (water-level landing; berth flanks for boats)
	local lowerCFrame = cframe * CFrame.new(0, lowerDeckHeight, upperLength / 2)
	local lowerDeck = createPart(
		"LowerBoardingDeck",
		Vector3.new(width, 1.2, lowerLength),
		lowerCFrame,
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true -- Stud surface
	)
	lowerDeck.Parent = model

	-- Lower deck side curbs
	local lowerLeftCurb = createPart(
		"LowerLeftCurb",
		Vector3.new(0.8, 0.6, lowerLength),
		lowerCFrame * CFrame.new(-width / 2 + 0.4, 0.8, 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	lowerLeftCurb.Parent = model

	local lowerRightCurb = createPart(
		"LowerRightCurb",
		Vector3.new(0.8, 0.6, lowerLength),
		lowerCFrame * CFrame.new(width / 2 - 0.4, 0.8, 0),
		palette.StructuresWood,
		Enum.Material.WoodPlanks,
		false,
		true
	)
	lowerRightCurb.Parent = model

	-- 3. Water-level Boarding Steps (pier stairs connecting upper deck to lower
	--    platform; stud surfaces per spec §3)
	local stepCount = 4
	local stepHeightDiff = (height - lowerDeckHeight) / stepCount
	local stepDepth = 2.0
	local stepWidth = width - 4 -- Generous 12-stud wide stairway
	local junctionZ = -lowerLength / 2 + upperLength / 2 -- Interface between upper and lower decks

	for i = 1, stepCount do
		local stepY = lowerDeckHeight + (i - 0.5) * stepHeightDiff
		local stepZ = junctionZ - (stepCount - i + 0.5) * stepDepth
		local stepPart = createPart(
			string.format("BoardingStep_%d", i),
			Vector3.new(stepWidth, stepHeightDiff + 0.2, stepDepth),
			cframe * CFrame.new(0, stepY, stepZ),
			palette.StructuresWood,
			Enum.Material.WoodPlanks,
			false,
			true -- Stud surface on treads
		)
		stepPart.Parent = model
	end

	-- 4. Climbable Ladder (Roblox TrussPart for swimmers climbing out of water onto upper deck)
	local ladderHeight = height + 4
	local ladderCFrame = upperCFrame * CFrame.new(width / 2 - 0.5, -ladderHeight / 2 + height + 0.6, 0)
	local ladder = Instance.new("TrussPart")
	ladder.Name = "ClimbableLadder"
	ladder.Size = Vector3.new(2, ladderHeight, 1)
	ladder.CFrame = ladderCFrame
	ladder.Style = Enum.Style.AlternatingSupports
	applyColor(ladder, palette.StructuresWood)
	ladder.Material = Enum.Material.WoodPlanks
	ladder.Anchored = true
	ladder.CanCollide = true
	ladder.CanTouch = false
	ladder.CanQuery = true
	ladder.CastShadow = false
	ladder.Parent = model

	-- 5. Pilings for both upper and lower decks (deep enough for dredged pockets)
	local pilingTotalHeight = pilingDepth + height
	local zPositions = {
		-length / 2 + 4,
		-upperLength / 2,
		junctionZ,
		upperLength / 2,
		length / 2 - 4,
	}

	for _, z in ipairs(zPositions) do
		local leftPiling = createPiling(cframe * CFrame.new(-width / 2 + 1.0, height, z), pilingTotalHeight, palette)
		leftPiling.Parent = model

		local rightPiling = createPiling(cframe * CFrame.new(width / 2 - 1.0, height, z), pilingTotalHeight, palette)
		rightPiling.Parent = model
	end

	-- 6. Mooring Berths distributed across the FULL pier span (cleat pairs on both
	--    flanks plus berth MooringNodes, spaced over >= 16-stud dredged pockets).
	--    Berths are computed over `length` (not just `lowerLength`) so the
	--    requested/default berth count is honored, and each berth is clamped to
	--    whichever deck actually exists at that z: the upper deck spans
	--    [-length/2, junctionZ] and the lower boarding deck spans
	--    [junctionZ, length/2], so every berth sits on a real deck.
	local berthOffsets = getBerthOffsets(berthCount, length, berthSpacing)
	for _, berthZ in berthOffsets do
		local onUpper = berthZ <= junctionZ
		local berthCF = if onUpper then upperCFrame else lowerCFrame
		local berthDeck = if onUpper then upperDeck else lowerDeck
		local berthLocalZ = if onUpper then berthZ + lowerLength / 2 else berthZ - upperLength / 2
		for side = -1, 1, 2 do
			local cleat =
				DockKit.createMooringCleat(berthCF * CFrame.new(side * (width / 2 - 1.0), 0.6, berthLocalZ), palette)
			cleat.Parent = model

			createMooringNode(berthDeck, CFrame.new(side * (width / 2), 0.6, berthLocalZ))
		end
	end

	-- 7. Bollards on both main dock and water-level boarding landing (honors bollardCount)
	for i = 1, bollardCount do
		if i == 1 then
			local upperBollard = DockKit.createBollard(upperCFrame * CFrame.new(-width / 2 + 1.2, 0.6, 0), palette)
			upperBollard.Parent = model
		else
			local side = if i % 2 == 0 then -1 else 1
			local lowerBollard = DockKit.createBollard(
				lowerCFrame * CFrame.new(side * (width / 2 - 1.2), 0.6, lowerLength / 2 - 3),
				palette
			)
			lowerBollard.Parent = model
		end
	end

	-- 8. Hanging Lanterns (alternating upper/lower decks; honors lanternCount)
	for i = 1, lanternCount do
		local onUpper = (i % 2 == 1)
		local side = if i % 4 <= 1 then -1 else 1
		if onUpper then
			local yaw = if side == -1 then math.rad(-90) else math.rad(90)
			local lantern = DockKit.createLanternPost(
				upperCFrame * CFrame.new(side * (width / 2 - 0.8), 0.6, -upperLength / 2 + 4) * CFrame.Angles(0, yaw, 0),
				palette
			)
			lantern.Parent = model
		else
			local yaw = if side == -1 then math.rad(-90) else math.rad(90)
			local lantern = DockKit.createLanternPost(
				lowerCFrame * CFrame.new(side * (width / 2 - 0.8), 0.6, lowerLength / 2 - 4) * CFrame.Angles(0, yaw, 0),
				palette
			)
			lantern.Parent = model
		end
	end

	-- 9. Studded Shore Gangway at the landward end of the upper deck (spec §3 studs law)
	if opts.gangway ~= false then
		local gangway = DockKit.createGangway(upperCFrame * CFrame.new(0, 0.6, -upperLength / 2), {
			width = 8,
			rise = height + 0.6,
			run = 12,
			palette = palette,
		})
		gangway.Parent = model
	end

	-- 10. Named MooringNodes for boat parking at both lower landing and upper pierhead
	createMooringNode(lowerDeck, CFrame.new(0, 0.6, lowerLength / 2))
	createMooringNode(upperDeck, CFrame.new(width / 2, 0.6, 0))

	return model
end

-- Standard factory entrance
function DockKit.createPier(cframe: CFrame, options: PierOptions?): Model
	local variant = (options and options.variant) or "SimpleFlat"
	if variant == "MultiLevel" then
		return DockKit.createMultiLevelPier(cframe, options)
	else
		return DockKit.createSimpleFlatPier(cframe, options)
	end
end

return DockKit
