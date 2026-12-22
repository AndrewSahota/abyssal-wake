--!strict
-- VfxController — Native-Roblox VFX layer for Kraken Seas.
-- Implements fwjelaa VFX method principles (deliberate timelines, bounded
-- lifetimes, mobile-safe emission rates, explicit cleanup, zero VFX Forge):
--   * Speed-scaled boat hull wake Trail + bow spray ParticleEmitters
--   * Cannon fire flash/smoke burst + expanding shockwave ring mesh on impact
--   * P8 world-space floating damage numbers
--   * 4-layer CylinderHandleAdornment Kraken AoE telegraphs (dark outline,
--     base fill, easing progress fill, bright rim) driven by GetServerTimeNow()
--   * Brief damage screen-vignette flash

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local VfxController = {}

--------------------------------------------------------------------
-- Tunables
--------------------------------------------------------------------
local PLAYER_BOAT_TAG = "PlayerBoat"
local WAKE_POLL_INTERVAL = 0.25
local WAKE_MIN_SPEED = 10 -- studs/s before bow spray/wake trail activates
local WAKE_MAX_SPEED = 180
local WAKE_MAX_DISTANCE = 420 -- cull wake updates beyond this distance
local TELEGRAPH_FLAT = CFrame.Angles(math.rad(90), 0, 0)
local TELEGRAPH_MAX_CONCURRENT = 8
local IMPACT_MAX_DISTANCE = 320

local COLOR_FOAM = Color3.fromRGB(228, 246, 255)
local COLOR_SHOCKWAVE_WATER = Color3.fromRGB(186, 236, 255)
local COLOR_SHOCKWAVE_HIT = Color3.fromRGB(255, 198, 92)
local COLOR_DANGER_DARK = Color3.fromRGB(92, 16, 16)
local COLOR_DANGER_BODY = Color3.fromRGB(242, 72, 64)
local COLOR_DANGER_RIM = Color3.fromRGB(255, 184, 176)

--------------------------------------------------------------------
-- State
--------------------------------------------------------------------
local initialized = false
local running = false
local fxFolder: Folder? = nil
local vignetteFrame: Frame? = nil
local wakeHandles: {
	[Model]: {
		trail: Trail,
		sprayLeft: ParticleEmitter,
		sprayRight: ParticleEmitter,
		root: BasePart,
	},
} =
	{}
local activeTelegraphs: { Instance } = {}

local function getFxFolder(): Folder
	if fxFolder ~= nil and fxFolder.Parent ~= nil then
		return fxFolder
	end
	local existing = workspace:FindFirstChild("KrakenClientVfx")
	if existing ~= nil and existing:IsA("Folder") then
		fxFolder = existing
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = "KrakenClientVfx"
	folder.Parent = workspace
	fxFolder = folder
	return folder
end

--------------------------------------------------------------------
-- Boat Wake & Bow Spray (Tier 3, speed-scaled, distance-culled)
--------------------------------------------------------------------
local function makeSprayEmitter(parent: Instance): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "BowSpray"
	emitter.Texture = "rbxasset://textures/particles/smoke_main.dds"
	emitter.Color = ColorSequence.new(COLOR_FOAM)
	emitter.LightEmission = 0.25
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.9),
		NumberSequenceKeypoint.new(1, 2.8),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Lifetime = NumberRange.new(0.45, 0.75)
	emitter.Speed = NumberRange.new(6, 13)
	emitter.SpreadAngle = Vector2.new(28, 18)
	emitter.Acceleration = Vector3.new(0, -34, 0)
	emitter.Drag = 2.5
	emitter.Rate = 0
	emitter.Enabled = true
	emitter.Parent = parent
	return emitter
end

local function attachWake(boat: Model)
	if wakeHandles[boat] ~= nil then
		return
	end
	local root = boat.PrimaryPart or boat:FindFirstChild("Hull") or boat:FindFirstChildWhichIsA("BasePart")
	if root == nil or not root:IsA("BasePart") then
		return
	end
	local halfX = math.max(3, root.Size.X * 0.42)
	local halfZ = math.max(5, root.Size.Z * 0.46)
	local waterOffsetY = -root.Size.Y * 0.35

	local aLeft = Instance.new("Attachment")
	aLeft.Name = "WakeLeft"
	aLeft.Position = Vector3.new(-halfX, waterOffsetY, halfZ)
	aLeft.Parent = root

	local aRight = Instance.new("Attachment")
	aRight.Name = "WakeRight"
	aRight.Position = Vector3.new(halfX, waterOffsetY, halfZ)
	aRight.Parent = root

	local trail = Instance.new("Trail")
	trail.Name = "HullWakeTrail"
	trail.Attachment0 = aLeft
	trail.Attachment1 = aRight
	trail.Lifetime = 1.6
	trail.MinLength = 1.5
	trail.FaceCamera = false
	trail.Color = ColorSequence.new(COLOR_FOAM)
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.48),
		NumberSequenceKeypoint.new(1, 1),
	})
	trail.WidthScale = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.0),
		NumberSequenceKeypoint.new(1, 1.8),
	})
	trail.Enabled = false
	trail.Parent = root

	local bowLeft = Instance.new("Attachment")
	bowLeft.Name = "BowSprayLeft"
	bowLeft.Position = Vector3.new(-halfX * 0.7, waterOffsetY, -halfZ * 0.9)
	bowLeft.Parent = root

	local bowRight = Instance.new("Attachment")
	bowRight.Name = "BowSprayRight"
	bowRight.Position = Vector3.new(halfX * 0.7, waterOffsetY, -halfZ * 0.9)
	bowRight.Parent = root

	wakeHandles[boat] = {
		trail = trail,
		sprayLeft = makeSprayEmitter(bowLeft),
		sprayRight = makeSprayEmitter(bowRight),
		root = root,
	}
end

local function updateWakes()
	local camera = workspace.CurrentCamera
	local camPos = if camera ~= nil then camera.CFrame.Position else nil

	for _, inst in CollectionService:GetTagged(PLAYER_BOAT_TAG) do
		if inst:IsA("Model") then
			attachWake(inst)
		end
	end

	for boat, handle in wakeHandles do
		if boat.Parent == nil or handle.root.Parent == nil then
			wakeHandles[boat] = nil
			continue
		end
		if camPos ~= nil and (handle.root.Position - camPos).Magnitude > WAKE_MAX_DISTANCE then
			handle.trail.Enabled = false
			handle.sprayLeft.Rate = 0
			handle.sprayRight.Rate = 0
			continue
		end
		local v = handle.root.AssemblyLinearVelocity
		local speed = math.sqrt(v.X * v.X + v.Z * v.Z)
		if speed >= WAKE_MIN_SPEED then
			local alpha = math.clamp((speed - WAKE_MIN_SPEED) / (WAKE_MAX_SPEED - WAKE_MIN_SPEED), 0, 1)
			handle.trail.Enabled = true
			local rate = math.floor(4 + alpha * 14)
			handle.sprayLeft.Rate = rate
			handle.sprayRight.Rate = rate
		else
			handle.trail.Enabled = false
			handle.sprayLeft.Rate = 0
			handle.sprayRight.Rate = 0
		end
	end
end

--------------------------------------------------------------------
-- Impact Shockwave, Floating Damage & Screen Vignette
--------------------------------------------------------------------

--- Spawns an expanding flat shockwave ring mesh/disc at `position`.
function VfxController.playImpact(position: Vector3, kind: string?)
	local camera = workspace.CurrentCamera
	if camera ~= nil and (camera.CFrame.Position - position).Magnitude > IMPACT_MAX_DISTANCE then
		return
	end
	local isWater = kind == "water" or kind == "splash"
	local color = if isWater then COLOR_SHOCKWAVE_WATER else COLOR_SHOCKWAVE_HIT
	local maxRadius = if isWater then 14 else 10

	local anchor = Instance.new("Part")
	anchor.Name = "ShockwaveAnchor"
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanTouch = false
	anchor.CanQuery = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	anchor.CFrame = CFrame.new(position)
	anchor.Parent = getFxFolder()

	local ring = Instance.new("CylinderHandleAdornment")
	ring.Name = "ShockwaveRing"
	ring.Adornee = anchor
	ring.CFrame = TELEGRAPH_FLAT
	ring.Height = 0.08
	ring.Radius = 1.2
	ring.InnerRadius = 0.5
	ring.Color3 = color
	ring.Transparency = 0.15
	ring.AlwaysOnTop = false
	ring.Parent = anchor

	local duration = if isWater then 0.42 else 0.3
	pcall(function()
		TweenService:Create(
			ring,
			TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Radius = maxRadius, InnerRadius = maxRadius - 0.6, Transparency = 1 }
		):Play()
	end)
	Debris:AddItem(anchor, duration + 0.08)
end

--- Spawns a brief muzzle glow pulse (pairs with CombatController's burst emitters).
function VfxController.playCannonFire(worldPos: Vector3)
	local anchor = Instance.new("Part")
	anchor.Name = "CannonFlashAnchor"
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanTouch = false
	anchor.CanQuery = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	anchor.CFrame = CFrame.new(worldPos)
	anchor.Parent = getFxFolder()

	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 210, 120)
	light.Brightness = 4
	light.Range = 20
	light.Shadows = false
	light.Parent = anchor

	pcall(function()
		TweenService:Create(light, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Brightness = 0,
			Range = 6,
		}):Play()
	end)
	Debris:AddItem(anchor, 0.22)
end

--- P8 crisp outlined floating damage popup in world space.
function VfxController.playDamageNumber(worldPos: Vector3, amount: number, isCrit: boolean?)
	local anchor = Instance.new("Part")
	anchor.Name = "DmgNumAnchor"
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanTouch = false
	anchor.CanQuery = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	anchor.CFrame = CFrame.new(worldPos + Vector3.new(0, 2.5, 0))
	anchor.Parent = getFxFolder()

	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.fromOffset(if isCrit then 140 else 100, 40)
	bb.AlwaysOnTop = true
	bb.LightInfluence = 0
	bb.Adornee = anchor
	bb.Parent = anchor

	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.FredokaOne
	label.TextSize = if isCrit then 28 else 22
	label.TextColor3 = if isCrit then Color3.fromRGB(255, 110, 72) else Color3.fromRGB(255, 234, 120)
	label.Text = if isCrit then string.format("%d!", math.floor(amount)) else tostring(math.floor(amount))
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 2.2
	stroke.Color = Color3.fromRGB(16, 12, 10)
	stroke.Parent = label
	label.Parent = bb

	pcall(function()
		TweenService:Create(
			anchor,
			TweenInfo.new(0.85, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ CFrame = anchor.CFrame + Vector3.new(0, 7, 0) }
		):Play()
		TweenService
			:Create(
				label,
				TweenInfo.new(0.85, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
				{ TextTransparency = 1 }
			)
			:Play()
	end)
	Debris:AddItem(anchor, 0.9)
end

--- Brief red screen-edge vignette pulse when taking damage.
function VfxController.flashDamageVignette(intensity: number?)
	local frame = vignetteFrame
	if frame == nil then
		return
	end
	local alpha = math.clamp(intensity or 0.45, 0.15, 0.75)
	frame.BackgroundTransparency = 1 - alpha
	frame.Visible = true
	pcall(function()
		TweenService:Create(
			frame,
			TweenInfo.new(0.32, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ BackgroundTransparency = 1 }
		):Play()
	end)
end

--------------------------------------------------------------------
-- 4-Layer HandleAdornment Kraken AoE Telegraphs (fwjelaa method)
-- Layers: dark outline -> base fill -> easing progress fill -> bright rim
--------------------------------------------------------------------

local function makeDisc(
	anchor: BasePart,
	radius: number,
	innerRadius: number,
	yLift: number,
	color: Color3,
	transparency: number
): CylinderHandleAdornment
	local disc = Instance.new("CylinderHandleAdornment")
	disc.Adornee = anchor
	disc.CFrame = CFrame.new(0, yLift, 0) * TELEGRAPH_FLAT
	disc.Height = 0.03
	disc.Radius = radius
	disc.InnerRadius = innerRadius
	disc.Color3 = color
	disc.Transparency = transparency
	disc.AlwaysOnTop = false
	disc.Parent = anchor
	return disc
end

--- Shows a 4-layer circular warning synchronized to `startedAt` (GetServerTimeNow).
function VfxController.showTelegraph(position: Vector3, radius: number, duration: number, startedAt: number?)
	if #activeTelegraphs >= TELEGRAPH_MAX_CONCURRENT then
		local oldest = table.remove(activeTelegraphs, 1)
		if oldest ~= nil then
			oldest:Destroy()
		end
	end

	local now = 0
	pcall(function()
		now = workspace:GetServerTimeNow()
	end)
	local elapsed = if startedAt ~= nil and now > 0 then math.max(0, now - startedAt) else 0
	local remaining = math.max(0.05, duration - elapsed)

	local anchor = Instance.new("Part")
	anchor.Name = "KrakenTelegraph"
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanTouch = false
	anchor.CanQuery = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	anchor.CFrame = CFrame.new(position.X, position.Y + 0.12, position.Z)
	anchor.Parent = getFxFolder()
	table.insert(activeTelegraphs, anchor)

	local r = math.max(2, radius)
	local outline = makeDisc(anchor, r + 0.35, r - 0.1, 0.00, COLOR_DANGER_DARK, 0.2)
	local baseFill = makeDisc(anchor, r, 0, 0.014, COLOR_DANGER_BODY, 0.78)
	local startProgressRadius = math.max(0.2, r * math.clamp(elapsed / math.max(0.05, duration), 0, 1))
	local progressFill = makeDisc(anchor, startProgressRadius, 0, 0.028, COLOR_DANGER_BODY, 0.45)
	local rim = makeDisc(anchor, r - 0.12, math.max(0, r - 0.42), 0.042, COLOR_DANGER_RIM, 0.05)

	pcall(function()
		TweenService
			:Create(
				progressFill,
				TweenInfo.new(remaining, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
				{ Radius = r }
			)
			:Play()
	end)

	task.delay(remaining, function()
		if anchor.Parent == nil then
			return
		end
		-- Pop flash on damage frame, then fade in 0.22s
		baseFill.Color3 = Color3.new(1, 1, 1)
		progressFill.Color3 = Color3.new(1, 1, 1)
		rim.Color3 = Color3.new(1, 1, 1)
		for _, layer in { outline, baseFill, progressFill, rim } do
			pcall(function()
				TweenService:Create(layer, TweenInfo.new(0.22), { Transparency = 1 }):Play()
			end)
		end
		task.delay(0.25, function()
			local idx = table.find(activeTelegraphs, anchor)
			if idx ~= nil then
				table.remove(activeTelegraphs, idx)
			end
			if anchor.Parent ~= nil then
				anchor:Destroy()
			end
		end)
	end)
end

function VfxController.clearTelegraphs()
	for _, inst in activeTelegraphs do
		if inst.Parent ~= nil then
			inst:Destroy()
		end
	end
	activeTelegraphs = {}
end

--------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------
function VfxController.init()
	if initialized then
		return
	end
	initialized = true
	running = true

	local player = Players.LocalPlayer
	if player ~= nil then
		local playerGui = player:FindFirstChildOfClass("PlayerGui") or player:WaitForChild("PlayerGui", 5)
		if playerGui ~= nil then
			local stale = playerGui:FindFirstChild("KrakenVfxOverlay")
			if stale ~= nil then
				stale:Destroy()
			end
			local sg = Instance.new("ScreenGui")
			sg.Name = "KrakenVfxOverlay"
			sg.IgnoreGuiInset = true
			sg.ResetOnSpawn = false
			sg.DisplayOrder = 8
			sg.Parent = playerGui

			local vig = Instance.new("Frame")
			vig.Name = "DamageVignette"
			vig.Size = UDim2.fromScale(1, 1)
			vig.BackgroundColor3 = Color3.fromRGB(220, 42, 36)
			vig.BackgroundTransparency = 1
			vig.BorderSizePixel = 0
			vig.Active = false
			vig.Parent = sg
			vignetteFrame = vig
		end
	end

	task.spawn(function()
		while running do
			pcall(updateWakes)
			task.wait(WAKE_POLL_INTERVAL)
		end
	end)

	-- Ensure RunService reference stays valid in strict analysis
	local _ = RunService
end

function VfxController.destroy()
	running = false
	VfxController.clearTelegraphs()
	wakeHandles = {}
	if fxFolder ~= nil then
		fxFolder:Destroy()
		fxFolder = nil
	end
	vignetteFrame = nil
	initialized = false
end

return VfxController
