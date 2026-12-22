--!strict
-- CliffKit.luau
-- Pure Luau factory functions for stylized stepped cliffs, corner wedges,
-- sea stacks, and ramp inclines.
-- Specifications: KRAKEN-SEAS-MAP-ARCHITECTURE-PLAN.md §1 & §3.
--
-- Modernization pass (2026-11-15, per SPEC-ARCHIPELAGO-MODERNIZATION.md Phase 2):
--   NEW createSteppedTerraces: multi-tier stepped terrain built from stacked
--     horizontal slabs (3–8 studs thick, clamped) with 45° chamfered wedge
--     borders on each exposed terrace rim; optional `dockDistance` caps the
--     summit elevation via the parabolic dock-apron profile.
--   NEW parabolicTierY: parabolic tier-profile helper — elevation holds at
--     `apronHeight` (default Y ≤ 10) within `dockRadius` (default 120 studs)
--     of a dock, then rises parabolically toward `summitHeight` over
--     `rampLength` studs.
--   NEW createStonePath: direct stone-path cut (dock → square/landmark) as a
--     run of flush Enum.SurfaceType.Studs slabs; run length is clamped to
--     maxWalkSeconds × walkSpeed (default 25s at 16 studs/s = 400 studs) so
--     foot transit stays under budget.
--   NEW estimateWalkSeconds: foot-transit estimator (16 studs/s default).
--   CHANGED RampInclineOptions: optional `studs` flag applies
--     Enum.SurfaceType.Studs to the central walking tread (default false).
--   All pre-existing exports and default behaviors are unchanged
--   (backward compatible; every new parameter is optional).

local Palettes = require(script.Parent.Palettes)

export type SteppedCliffOptions = {
	size: Vector3?,
	steps: number?,
	insetPerStep: number?,
	bevelSize: number?,
	topCap: boolean?,
	topCapThickness: number?,
	rockColor: Color3?,
	groundColor: Color3?,
	name: string?,
}

export type CornerWedgeOptions = {
	size: Vector3?,
	steps: number?,
	bevelSize: number?,
	topCap: boolean?,
	topCapThickness: number?,
	rockColor: Color3?,
	groundColor: Color3?,
	name: string?,
}

export type SeaStackOptions = {
	height: number?,
	baseRadius: number?,
	topRadius: number?,
	tiers: number?,
	hasFoliageCap: boolean?,
	rockColor: Color3?,
	groundColor: Color3?,
	foliageColor: Color3?,
	name: string?,
}

export type RampInclineOptions = {
	width: number?,
	rise: number?,
	length: number?,
	curbWidth: number?,
	curbHeight: number?,
	curbBevel: number?,
	studs: boolean?,
	rockColor: Color3?,
	pathColor: Color3?,
	name: string?,
}

export type TierProfileOptions = {
	apronHeight: number?,
	dockRadius: number?,
	rampLength: number?,
}

export type SteppedTerracesOptions = {
	footprint: Vector2?,
	summitHeight: number?,
	slabThickness: number?,
	insetPerTier: number?,
	dockDistance: number?,
	apronHeight: number?,
	dockRadius: number?,
	rampLength: number?,
	rockColor: Color3?,
	groundColor: Color3?,
	name: string?,
}

export type StonePathOptions = {
	width: number?,
	slabThickness: number?,
	spacing: number?,
	studs: boolean?,
	maxWalkSeconds: number?,
	walkSpeed: number?,
	pathColor: Color3?,
	name: string?,
}

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

local function createStructuralPart(
	cf: CFrame,
	size: Vector3,
	color: Color3,
	parent: Instance,
	partType: string?
): BasePart
	local part = Instance.new(partType or "Part") :: BasePart
	part.Anchored = true
	part.CanCollide = true
	part.CanTouch = false -- DockKit parity: walkable structural parts stay touch-deaf (C-9 posture)
	part.CanQuery = true
	part.CastShadow = true
	part.Material = Enum.Material.SmoothPlastic
	part.Color = color
	part.Size = size
	part.CFrame = cf
	part.Parent = parent
	return part
end

local function createDecorativePart(
	cf: CFrame,
	size: Vector3,
	color: Color3,
	parent: Instance,
	partType: string?
): BasePart
	local part = Instance.new(partType or "Part") :: BasePart
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Material = Enum.Material.SmoothPlastic
	part.Color = color
	part.Size = size
	part.CFrame = cf
	part.Parent = parent
	return part
end

--------------------------------------------------------------------------------
-- Modernization Constants (SPEC-ARCHIPELAGO-MODERNIZATION.md Phase 2)
--------------------------------------------------------------------------------

-- Stepped-terrace slabs stay within this thickness band (studs).
local SLAB_MIN_THICKNESS = 3
local SLAB_MAX_THICKNESS = 8
-- Parabolic dock-apron tier profile defaults (Y <= 10 within 120 studs of dock).
local DEFAULT_APRON_HEIGHT = 10
local DEFAULT_DOCK_RADIUS = 120
local DEFAULT_RAMP_LENGTH = 200
-- Stone-path walk budget: 25s at 16 studs/s = 400 stud maximum run.
local DEFAULT_WALK_SPEED = 16
local DEFAULT_MAX_WALK_SECONDS = 25

--------------------------------------------------------------------------------
-- Profile & Measurement Helpers
--------------------------------------------------------------------------------

--- Parabolic tier-profile helper: elevation stays pinned at `apronHeight`
--- (default Y: 10) within `dockRadius` (default 120 studs) of a dock, then
--- rises along a parabola toward `summitHeight` over `rampLength` studs.
--- Preserves the 360° dock sightline clearance law (§1.1 Pass 3).
local function parabolicTierY(distanceFromDock: number, summitHeight: number, options: TierProfileOptions?): number
	local opts = options or {}
	local apronHeight = math.min(opts.apronHeight or DEFAULT_APRON_HEIGHT, summitHeight)
	local dockRadius = opts.dockRadius or DEFAULT_DOCK_RADIUS
	local rampLength = math.max(1, opts.rampLength or DEFAULT_RAMP_LENGTH)
	if distanceFromDock <= dockRadius then
		return apronHeight
	end
	local t = math.clamp((distanceFromDock - dockRadius) / rampLength, 0, 1)
	return apronHeight + (summitHeight - apronHeight) * t * t
end

--- Estimates foot-transit seconds across `distance` studs at `walkSpeed`
--- (default 16 studs/s) for dock-to-landmark walk budget checks.
local function estimateWalkSeconds(distance: number, walkSpeed: number?): number
	return distance / math.max(1, walkSpeed or DEFAULT_WALK_SPEED)
end

--------------------------------------------------------------------------------
-- Factory Functions
--------------------------------------------------------------------------------

--- Creates a stepped cliff model with tiered rock slabs, chamfered bevels, and an optional top ground cap.
local function createSteppedCliff(cframe: CFrame, palette: Palettes.Palette, options: SteppedCliffOptions?): Model
	local opts = options or {}
	local size = opts.size or Vector3.new(32, 18, 16)
	local steps = math.clamp(opts.steps or 3, 1, 10)
	local inset = opts.insetPerStep or 3
	local bevel = opts.bevelSize or 1
	local topCap = if opts.topCap ~= nil then opts.topCap else true
	local topCapThickness = opts.topCapThickness or 1
	local rockColor = opts.rockColor or palette.PathRockTrim
	local groundColor = opts.groundColor or palette.Ground
	local name = opts.name or "SteppedCliff"

	local model = Instance.new("Model")
	model.Name = name

	local tierHeight = size.Y / steps
	local basePart: BasePart? = nil

	for i = 1, steps do
		local frontZ = -size.Z / 2 + (i - 1) * inset
		local backZ = size.Z / 2
		local tierDepth = math.max(2, backZ - frontZ)
		local tierCenterZ = (frontZ + backZ) / 2
		local tierBottomY = (i - 1) * tierHeight
		local tierTopY = i * tierHeight
		-- The ground cap abuts a shortened top slab so the walkable summit
		-- lands exactly on size.Y (no ceiling overshoot, no coplanar faces).
		if i == steps and topCap then
			tierTopY = math.max(tierBottomY + 1, tierTopY - topCapThickness)
		end
		local slabHeight = tierTopY - tierBottomY
		local tierWidth = size.X

		-- Main rock tier slab
		local slabCF = cframe * CFrame.new(0, (tierBottomY + tierTopY) / 2, tierCenterZ)
		local slab = createStructuralPart(slabCF, Vector3.new(tierWidth, slabHeight, tierDepth), rockColor, model)

		if i == 1 then
			basePart = slab
		end

		-- Chamfered front bevel wedge
		if bevel > 0.1 and tierDepth > bevel * 2 then
			local bevelWedgeCF = cframe
				* CFrame.new(0, tierTopY - bevel / 2, frontZ + bevel / 2)
				* CFrame.Angles(0, math.pi, 0)
			createStructuralPart(bevelWedgeCF, Vector3.new(tierWidth, bevel, bevel), rockColor, model, "WedgePart")
		end

		-- Top ground cap on highest tier (spans [size.Y - capT, size.Y])
		if i == steps and topCap then
			local capCF = cframe * CFrame.new(0, size.Y - topCapThickness / 2, tierCenterZ)
			createStructuralPart(capCF, Vector3.new(tierWidth, topCapThickness, tierDepth), groundColor, model)
		end
	end

	-- Decorative accent stones at base corners (phone/GPU budget friendly)
	createDecorativePart(
		cframe * CFrame.new(-size.X * 0.42, 0.45, -size.Z * 0.5 - 0.6) * CFrame.Angles(0, 0.25, 0.1),
		Vector3.new(2.2, 0.9, 1.8),
		rockColor,
		model
	)
	createDecorativePart(
		cframe * CFrame.new(size.X * 0.38, 0.55, -size.Z * 0.5 - 0.5) * CFrame.Angles(0, -0.3, -0.08),
		Vector3.new(2.4, 1.1, 1.9),
		rockColor,
		model
	)

	model.PrimaryPart = basePart
	return model
end

--- Creates a corner wedge cliff connecting perpendicular cliff terraces.
local function createCornerWedge(cframe: CFrame, palette: Palettes.Palette, options: CornerWedgeOptions?): Model
	local opts = options or {}
	local size = opts.size or Vector3.new(18, 18, 18)
	local steps = math.clamp(opts.steps or 3, 1, 8)
	local bevel = opts.bevelSize or 1
	local topCap = if opts.topCap ~= nil then opts.topCap else true
	local topCapThickness = opts.topCapThickness or 1
	local rockColor = opts.rockColor or palette.PathRockTrim
	local groundColor = opts.groundColor or palette.Ground
	local name = opts.name or "CornerWedge"

	local model = Instance.new("Model")
	model.Name = name

	local tierHeight = size.Y / steps
	local basePart: BasePart? = nil

	for i = 1, steps do
		local fraction = (steps - i + 1) / steps
		local tierX = size.X * fraction
		local tierZ = size.Z * fraction
		local tierBottomY = (i - 1) * tierHeight
		local tierTopY = i * tierHeight
		-- The ground cap abuts a shortened top wedge so the walkable summit
		-- lands exactly on size.Y (no ceiling overshoot, no coplanar faces).
		if i == steps and topCap then
			tierTopY = math.max(tierBottomY + 1, tierTopY - topCapThickness)
		end
		local slabHeight = tierTopY - tierBottomY
		local tierY = (tierBottomY + tierTopY) / 2

		local offset = Vector3.new(size.X / 2 - tierX / 2, tierY, size.Z / 2 - tierZ / 2)
		local wedgeCF = cframe * CFrame.new(offset)

		local wedge =
			createStructuralPart(wedgeCF, Vector3.new(tierX, slabHeight, tierZ), rockColor, model, "CornerWedgePart")

		if i == 1 then
			basePart = wedge
		end

		-- Chamfered side wedge trims
		if bevel > 0.1 and tierX > bevel * 3 and tierZ > bevel * 3 then
			local sideWedgeCF = cframe
				* CFrame.new(size.X / 2 - tierX, tierY, size.Z / 2 - tierZ / 2)
				* CFrame.Angles(0, math.pi / 2, 0)
			createStructuralPart(sideWedgeCF, Vector3.new(tierZ, slabHeight, bevel), rockColor, model, "WedgePart")
		end

		-- Top ground cap (spans [size.Y - capT, size.Y])
		if i == steps and topCap then
			local capOffset = Vector3.new(size.X / 2 - tierX / 2, size.Y - topCapThickness / 2, size.Z / 2 - tierZ / 2)
			createStructuralPart(
				cframe * CFrame.new(capOffset),
				Vector3.new(tierX, topCapThickness, tierZ),
				groundColor,
				model
			)
		end
	end

	-- Decorative accent rock at foot of corner
	createDecorativePart(
		cframe * CFrame.new(-size.X * 0.35, 0.5, -size.Z * 0.35) * CFrame.Angles(0, 0.5, 0),
		Vector3.new(2.0, 1.0, 2.0),
		rockColor,
		model
	)

	model.PrimaryPart = basePart
	return model
end

--- Creates a natural faceted sea stack pillar rising out of the water.
local function createSeaStack(cframe: CFrame, palette: Palettes.Palette, options: SeaStackOptions?): Model
	local opts = options or {}
	local height = opts.height or 32
	local baseRadius = opts.baseRadius or 10
	local topRadius = opts.topRadius or 5
	local tiers = math.clamp(opts.tiers or 4, 2, 8)
	local hasFoliageCap = if opts.hasFoliageCap ~= nil then opts.hasFoliageCap else false
	local rockColor = opts.rockColor or palette.PathRockTrim
	local groundColor = opts.groundColor or palette.Ground
	local foliageColor = opts.foliageColor or palette.Foliage
	local name = opts.name or "SeaStack"

	local model = Instance.new("Model")
	model.Name = name

	local tierHeight = height / tiers
	local basePart: BasePart? = nil

	for i = 1, tiers do
		local t = (i - 1) / math.max(1, tiers - 1)
		local radius = baseRadius * (1 - t) + topRadius * t
		local tierY = (i - 0.5) * tierHeight
		local rotation = math.rad((i - 1) * 22.5)

		-- Main faceted block (orthogonal)
		local cfMain = cframe * CFrame.new(0, tierY, 0) * CFrame.Angles(0, rotation, 0)
		local slab = createStructuralPart(cfMain, Vector3.new(radius * 1.8, tierHeight, radius * 1.8), rockColor, model)

		if i == 1 then
			basePart = slab
		end

		-- Cross faceted block (45 degree offset creating octagonal chiseled silhouette)
		local cfCross = cframe * CFrame.new(0, tierY, 0) * CFrame.Angles(0, rotation + math.pi / 4, 0)
		createStructuralPart(cfCross, Vector3.new(radius * 1.7, tierHeight * 0.98, radius * 1.7), rockColor, model)

		-- Chamfered ledge wedge
		if i > 1 and radius > 3 then
			local ledgeCF = cfMain * CFrame.new(0, tierHeight / 2 - 0.6, radius * 0.8) * CFrame.Angles(0, math.pi, 0)
			createStructuralPart(ledgeCF, Vector3.new(radius * 1.2, 1.2, 1.2), rockColor, model, "WedgePart")
		end
	end

	-- Top crown ground slab
	local topCrownCF = cframe * CFrame.new(0, height + 0.6, 0)
	createStructuralPart(topCrownCF, Vector3.new(topRadius * 1.6, 1.2, topRadius * 1.6), groundColor, model)

	-- Optional stylized foliage crown tufts
	if hasFoliageCap then
		createStructuralPart(
			topCrownCF * CFrame.new(0, 1.4, 0) * CFrame.Angles(0.05, 0.4, -0.05),
			Vector3.new(topRadius * 1.2, 1.8, topRadius * 1.2),
			foliageColor,
			model
		)
		createDecorativePart(
			topCrownCF * CFrame.new(topRadius * 0.4, 1.0, -topRadius * 0.3) * CFrame.Angles(0.1, -0.3, 0.1),
			Vector3.new(topRadius * 0.7, 1.2, topRadius * 0.7),
			foliageColor,
			model
		)
	end

	-- Waterline decorative rock chunks
	local offsets = {
		Vector3.new(baseRadius * 1.15, 0.5, 0),
		Vector3.new(-baseRadius * 0.85, 0.4, baseRadius * 0.85),
		Vector3.new(0, 0.6, -baseRadius * 1.1),
	}
	for idx, offset in offsets do
		createDecorativePart(
			cframe * CFrame.new(offset) * CFrame.Angles(0, idx * 1.2, 0.1),
			Vector3.new(2.4, 1.2, 2.2),
			rockColor,
			model
		)
	end

	model.PrimaryPart = basePart
	return model
end

--- Creates a walkable sloped ramp incline flanked by chamfered rock curbs.
local function createRampIncline(cframe: CFrame, palette: Palettes.Palette, options: RampInclineOptions?): Model
	local opts = options or {}
	local width = opts.width or 14
	local rise = opts.rise or 8
	local length = opts.length or 24
	local curbWidth = opts.curbWidth or 2
	local curbHeight = opts.curbHeight or 2
	local curbBevel = opts.curbBevel or 1
	local studs = if opts.studs ~= nil then opts.studs else false
	local rockColor = opts.rockColor or palette.PathRockTrim
	local pathColor = opts.pathColor or palette.PathRockTrim
	local name = opts.name or "RampIncline"

	local model = Instance.new("Model")
	model.Name = name

	-- Central walking tread ramp (rising along -Z)
	local rampCF = cframe * CFrame.new(0, rise / 2, -length / 2) * CFrame.Angles(0, math.pi, 0)
	local treadRamp = createStructuralPart(rampCF, Vector3.new(width, rise, length), pathColor, model, "WedgePart")
	if studs then
		treadRamp.TopSurface = Enum.SurfaceType.Studs
		treadRamp.BottomSurface = Enum.SurfaceType.Smooth
	end

	-- Left retaining rock curb
	local totalCurbHeight = rise + curbHeight
	local leftCurbCF = cframe
		* CFrame.new(-(width / 2 + curbWidth / 2), totalCurbHeight / 2, -length / 2)
		* CFrame.Angles(0, math.pi, 0)
	createStructuralPart(leftCurbCF, Vector3.new(curbWidth, totalCurbHeight, length), rockColor, model, "WedgePart")

	-- Right retaining rock curb
	local rightCurbCF = cframe
		* CFrame.new(width / 2 + curbWidth / 2, totalCurbHeight / 2, -length / 2)
		* CFrame.Angles(0, math.pi, 0)
	createStructuralPart(rightCurbCF, Vector3.new(curbWidth, totalCurbHeight, length), rockColor, model, "WedgePart")

	-- Chamfered curb top caps
	if curbBevel > 0.1 then
		local leftBevelCF = cframe
			* CFrame.new(-(width / 2 + curbWidth / 2), totalCurbHeight - curbBevel / 2, -length / 2)
		createDecorativePart(leftBevelCF, Vector3.new(curbWidth, curbBevel, length), rockColor, model)

		local rightBevelCF = cframe
			* CFrame.new(width / 2 + curbWidth / 2, totalCurbHeight - curbBevel / 2, -length / 2)
		createDecorativePart(rightBevelCF, Vector3.new(curbWidth, curbBevel, length), rockColor, model)
	end

	-- Decorative accent stones at ramp entrance
	createDecorativePart(
		cframe * CFrame.new(-(width / 2 + curbWidth + 1.2), 0.45, 1.0) * CFrame.Angles(0, 0.4, 0),
		Vector3.new(1.8, 0.9, 1.8),
		rockColor,
		model
	)
	createDecorativePart(
		cframe * CFrame.new(width / 2 + curbWidth + 1.0, 0.4, 0.8) * CFrame.Angles(0, -0.3, 0),
		Vector3.new(1.6, 0.8, 1.6),
		rockColor,
		model
	)

	model.PrimaryPart = treadRamp
	return model
end

--- Builds a multi-tier stepped mound from stacked horizontal slabs (3–8 studs
--- thick, clamped) with 45° chamfered wedge borders along each exposed terrace
--- rim. When `dockDistance` is provided, the summit is capped by the parabolic
--- dock-apron profile so terraces near a dock never rise above the apron height.
local function createSteppedTerraces(cframe: CFrame, palette: Palettes.Palette, options: SteppedTerracesOptions?): Model
	local opts = options or {}
	local footprint = opts.footprint or Vector2.new(64, 64)
	local requestedSummit = opts.summitHeight or 40
	local insetPerTier = opts.insetPerTier or 5
	local rockColor = opts.rockColor or palette.PathRockTrim
	local groundColor = opts.groundColor or palette.Ground
	local name = opts.name or "SteppedTerraces"

	local summitHeight = math.max(requestedSummit, SLAB_MIN_THICKNESS)
	if opts.dockDistance ~= nil then
		local allowed = parabolicTierY(opts.dockDistance, requestedSummit, {
			apronHeight = opts.apronHeight,
			dockRadius = opts.dockRadius,
			rampLength = opts.rampLength,
		})
		summitHeight = math.max(math.min(requestedSummit, allowed), SLAB_MIN_THICKNESS)
	end

	local slabThickness = math.clamp(opts.slabThickness or 6, SLAB_MIN_THICKNESS, SLAB_MAX_THICKNESS)
	local tierCount = math.max(1, math.ceil(summitHeight / slabThickness))
	local slabHeight = summitHeight / tierCount

	local model = Instance.new("Model")
	model.Name = name

	local basePart: BasePart? = nil

	for i = 1, tierCount do
		local inset = (i - 1) * insetPerTier
		local tierWidth = math.max(8, footprint.X - inset * 2)
		local tierDepth = math.max(8, footprint.Y - inset * 2)
		local slabBottomY = (i - 1) * slabHeight
		local slabTopY = i * slabHeight
		-- The ground cap abuts a shortened top slab so the walkable summit
		-- lands exactly on summitHeight (no ceiling overshoot, no coplanar faces).
		if i == tierCount then
			slabTopY = math.max(slabBottomY + 1, summitHeight - 1)
		end
		local slabCF = cframe * CFrame.new(0, (slabBottomY + slabTopY) / 2, 0)
		local slab =
			createStructuralPart(slabCF, Vector3.new(tierWidth, slabTopY - slabBottomY, tierDepth), rockColor, model)

		if i == 1 then
			basePart = slab
		end

		-- 45° chamfered wedge border on the exposed front terrace rim (front
		-- face only). Mid tiers: the wedge sits ON the exposed ledge between
		-- this slab and the inset tier above, its vertical back face flush
		-- against the upper tier's riser, slope descending outward. Summit:
		-- the wedge hangs off the top slab's front face, flush with the
		-- walkable ceiling, slope descending outward from the summit edge.
		local chamfer = math.min(slabHeight / 2, 2)
		if chamfer > 0.1 and tierWidth > chamfer * 3 then
			if i < tierCount then
				local upperDepth = math.max(8, footprint.Y - i * insetPerTier * 2)
				local rimCF = cframe * CFrame.new(0, i * slabHeight + chamfer / 2, -upperDepth / 2 - chamfer / 2)
				createStructuralPart(rimCF, Vector3.new(tierWidth, chamfer, chamfer), rockColor, model, "WedgePart")
			else
				local rimCF = cframe * CFrame.new(0, summitHeight - chamfer / 2, -tierDepth / 2 - chamfer / 2)
				createStructuralPart(rimCF, Vector3.new(tierWidth, chamfer, chamfer), rockColor, model, "WedgePart")
			end
		end

		-- Ground cap on the summit terrace (spans [summitHeight - 1, summitHeight])
		if i == tierCount then
			local capCF = cframe * CFrame.new(0, summitHeight - 0.5, 0)
			createStructuralPart(capCF, Vector3.new(tierWidth, 1, tierDepth), groundColor, model)
		end
	end

	-- Decorative accent stones at the base rim (C-9 flagged, budget friendly).
	createDecorativePart(
		cframe * CFrame.new(-footprint.X * 0.4, 0.45, -footprint.Y * 0.5 - 0.6) * CFrame.Angles(0, 0.3, 0.08),
		Vector3.new(2.2, 0.9, 1.8),
		rockColor,
		model
	)
	createDecorativePart(
		cframe * CFrame.new(footprint.X * 0.36, 0.5, -footprint.Y * 0.5 - 0.5) * CFrame.Angles(0, -0.35, -0.06),
		Vector3.new(2.4, 1.0, 1.9),
		rockColor,
		model
	)

	model.PrimaryPart = basePart
	return model
end

--- Cuts a direct stone path between two anchor CFrames (dock → square/landmark)
--- as a run of flush stone slabs with selective `Enum.SurfaceType.Studs` treads.
--- Slab elevations lerp between the two anchor heights so the path tracks
--- gentle rises instead of floating or burying. The run length is clamped to
--- `maxWalkSeconds × walkSpeed` (default 25s at 16 studs/s = 400 studs) so
--- foot transit stays under the §1.1 budget.
local function createStonePath(
	fromCFrame: CFrame,
	toCFrame: CFrame,
	palette: Palettes.Palette,
	options: StonePathOptions?
): Model
	local opts = options or {}
	local width = opts.width or 6
	local slabThickness = opts.slabThickness or 0.6
	local spacing = math.max(2, opts.spacing or 8)
	local studs = if opts.studs ~= nil then opts.studs else true
	local maxRun = (opts.maxWalkSeconds or DEFAULT_MAX_WALK_SECONDS) * (opts.walkSpeed or DEFAULT_WALK_SPEED)
	local pathColor = opts.pathColor or palette.PathRockTrim
	local name = opts.name or "StonePath"

	local model = Instance.new("Model")
	model.Name = name

	local origin = fromCFrame.Position
	local target = toCFrame.Position
	local startY = origin.Y
	local riseY = target.Y - startY
	local flat = Vector3.new(target.X - origin.X, 0, target.Z - origin.Z)
	local run = math.min(flat.Magnitude, maxRun)
	local direction = if flat.Magnitude > 0.001 then flat.Unit else Vector3.new(0, 0, -1)
	-- Yaw-only frame (flat direction, default up), so local Y maps 1:1 to world Y.
	local baseCF = CFrame.lookAt(origin, origin + direction)
	local slabCount = math.max(1, math.floor(run / spacing))
	local slabLength = math.max(2, run / slabCount)
	local basePart: BasePart? = nil

	for i = 1, slabCount do
		local along = (i - 0.5) * slabLength
		local t = if run > 0.001 then along / run else 0
		local lateral = if i % 2 == 0 then 0.35 else -0.35
		local slabCF = baseCF
			* CFrame.new(lateral, riseY * t + slabThickness / 2, -along)
			* CFrame.Angles(0, ((i % 3) - 1) * 0.02, 0)
		local slab = createStructuralPart(slabCF, Vector3.new(width, slabThickness, slabLength * 0.9), pathColor, model)
		if studs then
			slab.TopSurface = Enum.SurfaceType.Studs
			slab.BottomSurface = Enum.SurfaceType.Smooth
		else
			-- Explicit smooth surfaces: the flag is authoritative instead of
			-- inheriting the platform's Part surface defaults.
			slab.TopSurface = Enum.SurfaceType.Smooth
			slab.BottomSurface = Enum.SurfaceType.Smooth
		end
		if i == 1 then
			basePart = slab
		end
	end

	model.PrimaryPart = basePart
	return model
end

--------------------------------------------------------------------------------
-- Module Table
--------------------------------------------------------------------------------

local CliffKit = {
	createSteppedCliff = createSteppedCliff,
	createCornerWedge = createCornerWedge,
	createSeaStack = createSeaStack,
	createRampIncline = createRampIncline,
	createSteppedTerraces = createSteppedTerraces,
	createStonePath = createStonePath,
	parabolicTierY = parabolicTierY,
	estimateWalkSeconds = estimateWalkSeconds,
}

return table.freeze(CliffKit)
