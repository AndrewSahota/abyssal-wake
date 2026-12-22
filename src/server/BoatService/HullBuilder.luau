--!strict
-- HullBuilder — stylized multi-part tiered vessel visuals for BoatService
-- (Slice C1). Builds decorative, massless, non-collidable hull dressing welded
-- to the physics `Hull` BasePart so custom buoyancy/thrust/drag physics stay
-- 100% deterministic and VehicleSeat invariants never shift.
--
-- Tier silhouettes (boatTier 1..5):
--   1–2: Coastal Sloop (dark oak deck, warm hull trim, bowsprit, 1 mast + sail)
--   3–4: Brigantine (raised quarterdeck, twin masts/sails, gunwale rails, rudder)
--   5:   Galleon (gold-trimmed high stern cabin, stern lanterns, full rig)
--
-- Also owns the CrewBanner pennant (SurfaceGui) displaying the player's
-- filtered VIP banner text on the main mast.

local HullBuilder = {}

local DECOR_FOLDER_NAME = "HullDecor"
local BANNER_PART_NAME = "CrewBannerPennant"
local BANNER_GUI_NAME = "CrewBannerGui"

type TierPalette = {
	hull: Color3,
	trim: Color3,
	deck: Color3,
	sail: Color3,
	mast: Color3,
	accent: Color3,
}

local TIER_PALETTES: { [number]: TierPalette } = {
	[1] = {
		hull = Color3.fromRGB(98, 62, 38),
		trim = Color3.fromRGB(68, 42, 26),
		deck = Color3.fromRGB(142, 102, 64),
		sail = Color3.fromRGB(240, 232, 214),
		mast = Color3.fromRGB(88, 56, 34),
		accent = Color3.fromRGB(186, 138, 64),
	},
	[2] = {
		hull = Color3.fromRGB(88, 54, 34),
		trim = Color3.fromRGB(48, 86, 98),
		deck = Color3.fromRGB(152, 112, 72),
		sail = Color3.fromRGB(245, 240, 224),
		mast = Color3.fromRGB(82, 52, 32),
		accent = Color3.fromRGB(205, 162, 78),
	},
	[3] = {
		hull = Color3.fromRGB(74, 46, 32),
		trim = Color3.fromRGB(142, 42, 36),
		deck = Color3.fromRGB(148, 106, 68),
		sail = Color3.fromRGB(246, 234, 212),
		mast = Color3.fromRGB(76, 48, 30),
		accent = Color3.fromRGB(218, 174, 72),
	},
	[4] = {
		hull = Color3.fromRGB(54, 44, 48),
		trim = Color3.fromRGB(36, 96, 108),
		deck = Color3.fromRGB(134, 98, 66),
		sail = Color3.fromRGB(238, 242, 248),
		mast = Color3.fromRGB(64, 44, 32),
		accent = Color3.fromRGB(228, 186, 78),
	},
	[5] = {
		hull = Color3.fromRGB(42, 34, 38),
		trim = Color3.fromRGB(168, 42, 38),
		deck = Color3.fromRGB(156, 118, 74),
		sail = Color3.fromRGB(252, 244, 220),
		mast = Color3.fromRGB(58, 38, 28),
		accent = Color3.fromRGB(244, 198, 74),
	},
}

local function weldTo(root: BasePart, part: BasePart)
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = root
	weld.Part1 = part
	weld.Parent = part
end

local function makeDecorPart(
	parent: Instance,
	hull: BasePart,
	name: string,
	size: Vector3,
	localOffset: CFrame,
	color: Color3,
	material: Enum.Material
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = hull.CFrame * localOffset
	part.Color = color
	part.Material = material
	part.Massless = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	weldTo(hull, part)
	return part
end

-- Remember: Hull local +X = bow, -X = stern, +Z = starboard, -Z = port
-- (BOAT_YAW = 90 deg rotates local +X onto world -Z).
function HullBuilder.applyTierDecor(model: Model, hull: BasePart, boatTier: number, bannerText: string?): ()
	local existing = model:FindFirstChild(DECOR_FOLDER_NAME)
	if existing ~= nil then
		existing:Destroy()
	end

	local tier = math.clamp(math.floor(boatTier), 1, 5)
	local palette = TIER_PALETTES[tier]

	local decor = Instance.new("Folder")
	decor.Name = DECOR_FOLDER_NAME
	decor.Parent = model

	-- Paint the physics hull + core mast/sail to match the tier palette.
	hull.Color = palette.hull
	hull.Material = Enum.Material.WoodPlanks

	local baseMast = model:FindFirstChild("Mast")
	if baseMast ~= nil and baseMast:IsA("BasePart") then
		baseMast.Color = palette.mast
		baseMast.Material = Enum.Material.Wood
	end
	local baseSail = model:FindFirstChild("Sail")
	if baseSail ~= nil and baseSail:IsA("BasePart") then
		baseSail.Color = palette.sail
		baseSail.Material = Enum.Material.Fabric
	end

	local halfLen = hull.Size.X / 2
	local halfH = hull.Size.Y / 2
	local halfBeam = hull.Size.Z / 2

	-- Deck plank inlay
	makeDecorPart(
		decor,
		hull,
		"DeckInlay",
		Vector3.new(hull.Size.X - 1.2, 0.2, hull.Size.Z - 1.0),
		CFrame.new(0, halfH + 0.05, 0),
		palette.deck,
		Enum.Material.WoodPlanks
	)

	-- Port & starboard gunwales
	local railH = 0.8 + (if tier >= 3 then 0.35 else 0)
	local railW = 0.65
	for _, side in { -1, 1 } do
		makeDecorPart(
			decor,
			hull,
			if side == -1 then "GunwalePort" else "GunwaleStarboard",
			Vector3.new(hull.Size.X - 1, railH, railW),
			CFrame.new(0, halfH + railH / 2, side * (halfBeam - railW / 2)),
			palette.trim,
			Enum.Material.Wood
		)
	end

	-- Tapered prow / bowsprit
	local prow = makeDecorPart(
		decor,
		hull,
		"Prow",
		Vector3.new(4.2, hull.Size.Y * 0.9, hull.Size.Z * 0.65),
		CFrame.new(halfLen + 1.4, 0.15, 0),
		palette.trim,
		Enum.Material.Wood
	)
	prow.Shape = Enum.PartType.Block

	makeDecorPart(
		decor,
		hull,
		"Bowsprit",
		Vector3.new(7 + tier * 0.7, 0.6, 0.6),
		CFrame.new(halfLen + 3.6 + tier * 0.35, halfH + 1.0, 0) * CFrame.Angles(0, 0, math.rad(16)),
		palette.mast,
		Enum.Material.Wood
	)

	-- Stern rudder & transom cap
	makeDecorPart(
		decor,
		hull,
		"Rudder",
		Vector3.new(1.6, 2.8, 0.45),
		CFrame.new(-halfLen - 0.8, -0.4, 0),
		palette.trim,
		Enum.Material.Wood
	)
	makeDecorPart(
		decor,
		hull,
		"TransomTrim",
		Vector3.new(0.8, railH + 0.6, hull.Size.Z),
		CFrame.new(-halfLen + 0.3, halfH + railH / 2, 0),
		palette.accent,
		if tier >= 4 then Enum.Material.Metal else Enum.Material.Wood
	)

	-- Tier 3+ raised quarterdeck & secondary mast
	if tier >= 3 then
		makeDecorPart(
			decor,
			hull,
			"Quarterdeck",
			Vector3.new(6.8, 0.8, hull.Size.Z - 0.4),
			CFrame.new(-halfLen + 3.6, halfH + 0.45, 0),
			palette.deck,
			Enum.Material.WoodPlanks
		)
		makeDecorPart(
			decor,
			hull,
			"ForeMast",
			Vector3.new(1.1, 10.5, 1.1),
			CFrame.new(6.5, halfH + 5.25, 0),
			palette.mast,
			Enum.Material.Wood
		)
		makeDecorPart(
			decor,
			hull,
			"ForeSail",
			Vector3.new(0.3, 6.2, 6.5),
			CFrame.new(6.9, halfH + 6.0, 0),
			palette.sail,
			Enum.Material.Fabric
		)
		-- Main yardarm crossbar
		makeDecorPart(
			decor,
			hull,
			"MainYardarm",
			Vector3.new(0.5, 0.5, 9.6),
			CFrame.new(2.0, halfH + 10.5, 0),
			palette.mast,
			Enum.Material.Wood
		)
	end

	-- Tier 4+ stern lanterns
	if tier >= 4 then
		for _, side in { -1, 1 } do
			local lantern = makeDecorPart(
				decor,
				hull,
				if side == -1 then "SternLanternPort" else "SternLanternStarboard",
				Vector3.new(0.9, 1.1, 0.9),
				CFrame.new(-halfLen - 0.3, halfH + 2.4, side * (halfBeam - 0.9)),
				Color3.fromRGB(255, 204, 112),
				Enum.Material.Neon
			)
			local light = Instance.new("PointLight")
			light.Color = Color3.fromRGB(255, 200, 110)
			light.Brightness = 1.4
			light.Range = 16
			light.Parent = lantern
		end
	end

	-- Tier 5 gilded side trim & bow crown
	if tier >= 5 then
		for _, side in { -1, 1 } do
			makeDecorPart(
				decor,
				hull,
				if side == -1 then "GoldStripePort" else "GoldStripeStarboard",
				Vector3.new(hull.Size.X - 0.6, 0.35, 0.25),
				CFrame.new(0, halfH - 0.2, side * (halfBeam + 0.05)),
				palette.accent,
				Enum.Material.Metal
			)
		end
	end

	-- VIP CrewBanner pennant mounted near the main mast top
	HullBuilder.updateBanner(model, hull, bannerText or "")
end

function HullBuilder.updateBanner(model: Model, hull: BasePart, bannerText: string): ()
	local existing = model:FindFirstChild(BANNER_PART_NAME)
	local trimmed = string.gsub(bannerText, "^%s*(.-)%s*$", "%1")
	if trimmed == "" then
		if existing ~= nil then
			existing:Destroy()
		end
		return
	end

	local pennant: BasePart
	if existing ~= nil and existing:IsA("BasePart") then
		pennant = existing
	else
		local p = Instance.new("Part")
		p.Name = BANNER_PART_NAME
		p.Size = Vector3.new(5.5, 1.4, 0.15)
		p.Color = Color3.fromRGB(28, 38, 56)
		p.Material = Enum.Material.Fabric
		p.Massless = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CFrame = hull.CFrame * CFrame.new(0.8, hull.Size.Y / 2 + 13.5, 0)
		p.Parent = model
		weldTo(hull, p)
		pennant = p
	end

	local gui = pennant:FindFirstChild(BANNER_GUI_NAME)
	if gui == nil then
		local sg = Instance.new("SurfaceGui")
		sg.Name = BANNER_GUI_NAME
		sg.Face = Enum.NormalId.Right
		sg.LightInfluence = 0.2
		sg.PixelsPerStud = 40
		sg.Parent = pennant

		local label = Instance.new("TextLabel")
		label.Name = "BannerText"
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 1
		label.Font = Enum.Font.FredokaOne
		label.TextColor3 = Color3.fromRGB(255, 224, 120)
		label.TextScaled = true
		label.TextStrokeTransparency = 0.2
		label.TextStrokeColor3 = Color3.fromRGB(16, 20, 28)
		label.Text = trimmed
		label.Parent = sg
	else
		local label = gui:FindFirstChild("BannerText")
		if label ~= nil and label:IsA("TextLabel") then
			label.Text = trimmed
		end
	end
end

return HullBuilder
