--!strict
-- CombatController — client combat HUD + juice for Kraken Seas M2
-- (SPEC-M2 §6/§13/§14, SHARED COMBAT CONTRACT). Owns, in one combat layer:
--
--   * Gunner mode (seated in a "GunnerSeat" of a tagged "PlayerBoat",
--     watched through Humanoid.SeatPart): center cannon crosshair + aim arc
--     gauge. The ±CANNON.maxArcDeg server clamp (CombatService.clampAim,
--     CombatService/init.luau:462) is mirrored client-side: the gauge
--     needle pins at an arc edge and the crosshair tints coral when the
--     camera bearing is out of arc, so the feedback shows where the shot
--     will actually go. The server additionally raises every shot to its
--     fixed 18° muzzle elevation (CombatService/init.luau:79) — nothing
--     this HUD renders depends on it, so no mirror is needed.
--   * Fire paths — desktop: left-click or F while seated (SPEC-M2 §6.2);
--     touch: the 64x64 px FIRE pill, bottom-right above the bottom-25%
--     thumb-safe zone (SPEC-M2 §14.1/§14.4), chunky pill per
--     DIGEST-ui-references P9 (thick outline, top highlight, drop shadow).
--     Both send FireCannon(cameraLook) raw — the server clamps (PROTOCOL
--     §5.1). Zero fake UI: the tap fires; the reload strip is the honest
--     cooldown state; a tap during reload pulses the strip (the M2 remote
--     contract has no FireResult, so that response is local).
--   * Juice on fire (SPEC-M2 §6.6): camera recoil shake (decaying angular
--     offset bound above the default camera step), muzzle flash billboard +
--     smoke burst at the boat's CannonMount, and the cannon boom
--     rbxassetid://3149249837 (AUDIO-PACK combat_cannon_boom; 3D on the
--     mount, ±0.08 pitch jitter per AUDIO-PACK §2.2). The server bursts its
--     own flash/smoke at the mount (CombatService.muzzleBurst replicates);
--     this local layer is the shooter's zero-latency feedback.
--   * CannonHit(position, damage, kind): bounded-lifetime impact VFX at the
--     position (splash vs splinter+smoke by kind) plus a P8-style floating
--     damage popup (DIGEST-ui-references). No client impact audio — the
--     server's 3D cues already cover it.
--   * EncounterAlert / KrakenBanner: top-of-screen banner capsule
--     (DIGEST-ui-references P2 objective pattern), non-blocking
--     (Active = false), parked below HudController's waypoint strip so the
--     two never overlap. KrakenBanner uses SPEC-M2 §8.5's gold-on-teal
--     8 s hold. Displayed strings are server-composed (static alerts; the
--     kraken text is TextService-filtered server-side, SPEC-M2 §8.3).
--   * Hull smoke: while aboard, a Rate-driven ParticleEmitter on the Hull
--     enables when hullHp < 50% of maxHp (SHARED COMBAT CONTRACT build-time
--     attributes) and re-hides on repair; destroyed on unseat/death —
--     state-driven with a bounded instance lifetime, never an unbounded
--     emitter (DIGEST-vfx-method rules 5/6).
--
-- Remotes are created ONLY by main.server.lua (CONTRACT §4); each is
-- consumed with a bounded wait so a not-yet-wired M2 remote degrades to a
-- loud warning instead of hanging the client boot (CombatService's pattern).
-- Telemetry: nothing here pushes events — SPEC-M5 §2.3 emission is
-- server-side only, and the SPEC-M5 §1 catalog has no client-emitted event.

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local CombatData = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CombatData"))
local UiKit = require(script.Parent:WaitForChild("UiKit"))
local VfxController = require(script.Parent:WaitForChild("VfxController"))
local CameraController = require(script.Parent:WaitForChild("CameraController"))

local CombatController = {}

local CANNON = CombatData.CANNON

--------------------------------------------------------------------
-- Tuning — TUNE HERE AT PLAYTEST
--------------------------------------------------------------------
-- Thumb-safe zone (mirrors HudController's rule): interactive combat UI
-- keeps its BOTTOM edge above the bottom 25% of the screen.
local THUMB_ZONE_FRACTION = 0.25
local THUMB_SAFE_MARGIN = 8 -- px extra clearance above the thumb zone
local FIRE_BUTTON_SIZE = 64 -- px (SPEC-M2 §14.1: 64x64 touch fire button)
local FIRE_BUTTON_MARGIN_X = 16 -- px right-rail inset (§14.4: never the steer zone)
local ARC_WIDTH = 240 -- px aim-arc gauge width
local BANNER_TOP_Y = 56 -- px; cleanly below CompassController's 48px bar
local BANNER_WIDTH = 420 -- px
local BANNER_HEIGHT = 48 -- px (SPEC-M2 §8.5 minimum height)
local BANNER_HOLD_ALERT = 4.5 -- s
local BANNER_HOLD_KRAKEN = 8 -- s (SPEC-M2 §8.5)
local BANNER_FADE_TIME = 0.3 -- s
local RECOIL_BIND_NAME = "CombatController_RecoilShake"
local SHAKE_DURATION = 0.25 -- s (SPEC-M2 §6.6 recoil dip)
local SHAKE_PITCH_DEG = 1.4
local SHAKE_YAW_DEG = 0.8
local SHAKE_ROLL_DEG = 0.5
local MUZZLE_BURST_LIFETIME = 1.5 -- s; bounds the local burst holder
local FLASH_BILLBOARD_TIME = 0.15 -- s
local FLASH_LIGHT_TIME = 0.3 -- s (SPEC-M2 §6.6 muzzle flash)
local IMPACT_FX_LIFETIME = 1.2 -- s
local POPUP_LIFETIME = 0.9 -- s
local IMPACT_MAX_DISTANCE = 300 -- studs; farther impacts render nothing (TUNE)
local HULL_SMOKE_FRACTION = 0.5 -- smoke below 50% hullHp (the ask)
local HULL_SMOKE_RATE = 9 -- particles/s while damaged (TUNE)
-- Particle bursts: few, composed (DIGEST-vfx-method rule 3) — bounded :Emit()
-- counts, every holder Debris-bounded.
local FLASH_PARTICLE_COUNT = 12
local SMOKE_PARTICLE_COUNT = 8
local SPLASH_PARTICLE_COUNT = 18
local SPLINTER_PARTICLE_COUNT = 14

--------------------------------------------------------------------
-- Audio (AUDIO-PACK.md §1: recorded combat_cannon_boom id; §2.2 jitter)
--------------------------------------------------------------------

local SOUND_CANNON_BOOM = "rbxassetid://3149249837" -- fallback == recorded id

--------------------------------------------------------------------
-- Palette (greybox: flat colors, matches HudController's panel family)
--------------------------------------------------------------------

local COLOR_PANEL = UiKit.Colors.NavyDark
local COLOR_GOLD = UiKit.Colors.Gold
local COLOR_CORAL = UiKit.Colors.Coral
local COLOR_TEAL = UiKit.Colors.TealDark
local COLOR_TEXT = UiKit.Colors.TextPrimary
local COLOR_OUTLINE = UiKit.Colors.Outline -- P9 chunky-pill near-black outline
local COLOR_FLASH = Color3.fromRGB(255, 214, 140)
local COLOR_SMOKE = Color3.fromRGB(140, 140, 140)
local COLOR_SPLASH = Color3.fromRGB(225, 240, 245)
local COLOR_SPLINTER = Color3.fromRGB(133, 94, 58)
local COLOR_HULL_SMOKE = Color3.fromRGB(45, 45, 45)
local COLOR_TENTACLE = Color3.fromRGB(190, 120, 255)

-- World names/ids from the SHARED COMBAT CONTRACT and sibling services.
local PLAYER_BOAT_TAG = "PlayerBoat"
local GUNNER_SEAT_NAME = "GunnerSeat"
local CANNON_MOUNT_NAME = "CannonMount"

-- Bounded remote wait: a missing M2 remote warns and degrades its one path
-- instead of hanging the client boot (same pattern as CombatService).
local REMOTE_WAIT_TIMEOUT = 30

local rng = Random.new()

--------------------------------------------------------------------
-- Module state
--------------------------------------------------------------------

local initialized = false
local connections: { RBXScriptConnection } = {}
local characterConnections: { RBXScriptConnection } = {}
local ownedInstances: { Instance } = {}

-- The ScreenGui every element parents to: the existing "KrakenHud" when
-- HudController built it (SPEC-M2 §14.1), else a fallback owned here.
local gui: ScreenGui? = nil

-- Remote handles; nil = that one path is degraded (bounded wait timed out).
local fireCannonRemote: RemoteEvent? = nil

-- Gunner mode (live only while seated in a GunnerSeat of a tagged boat).
local gunnerSeat: VehicleSeat? = nil
local gunnerBoat: Model? = nil
local gunnerConnections: { RBXScriptConnection } = {}
local recoilBound = false
local boomSound: Sound? = nil
local shakeTimeLeft = 0 -- s of recoil shake remaining
local shakeSeed = 0
local lastFireAt = -math.huge -- os.clock() of the last client-accepted fire

-- Aboard state (any seat inside a tagged PlayerBoat) — hull smoke watcher.
local aboardHull: BasePart? = nil
local hullSmoke: ParticleEmitter? = nil
local aboardConnections: { RBXScriptConnection } = {}

-- GUI references (built in CombatController.init).
local crosshairFrame: Frame? = nil
local crosshairTicks: { Frame } = {}
local crosshairDot: Frame? = nil
local arcGauge: Frame? = nil
local arcNeedle: Frame? = nil
local fireShadow: Frame? = nil
local fireButton: TextButton? = nil
local reloadFill: Frame? = nil
local bannerFrame: Frame? = nil
local fxFolder: Folder? = nil

--------------------------------------------------------------------
-- Small helpers (greybox primitives only)
--------------------------------------------------------------------

local function makeCorner(parent: Instance, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
end

local remotesFolder: Instance? = nil

-- Bounded remote lookup; a missing remote is a loud degradation, not a hang.
local function waitForRemote(name: string): RemoteEvent?
	if remotesFolder == nil then
		remotesFolder = ReplicatedStorage:WaitForChild("Remotes")
	end
	local remote = remotesFolder:WaitForChild(name, REMOTE_WAIT_TIMEOUT)
	if remote == nil then
		warn("[CombatController] remote missing: " .. name .. " (is main.server.lua creating the M2 remote list?)")
		return nil
	end
	return remote :: RemoteEvent
end

-- Nearest ancestor model tagged "PlayerBoat", or nil (mirror of
-- CombatService/init.luau:346-355).
local function findPlayerBoat(instance: Instance): Model?
	local current: Instance? = instance
	while current ~= nil do
		if current:IsA("Model") and CollectionService:HasTag(current, PLAYER_BOAT_TAG) then
			return current :: Model
		end
		current = current.Parent
	end
	return nil
end

-- The boat's CannonMount part (SHARED COMBAT CONTRACT stern station), or nil.
local function findCannonMount(boat: Model): BasePart?
	local mount = boat:FindFirstChild(CANNON_MOUNT_NAME, true)
	if mount ~= nil and mount:IsA("BasePart") then
		return mount
	end
	return nil
end

--------------------------------------------------------------------
-- Particle emitters — engine built-in textures (rbxasset://), i.e.
-- honestly-labelled placeholders until the M6 art pass. Every burst emitter
-- is Enabled = false and fired with a bounded :Emit() count; the hull-smoke
-- emitter is the one Rate-driven instance and its lifetime is bounded by the
-- seat/death cleanup, not by a leak (DIGEST-vfx-method rules 5/6).
--------------------------------------------------------------------

local function makeFlashEmitter(): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = "rbxasset://textures/particles/sparkles_main.dds" -- engine placeholder
	emitter.Color = ColorSequence.new(COLOR_FLASH)
	emitter.LightEmission = 1
	emitter.Size = NumberSequence.new(1.6)
	emitter.Transparency = NumberSequence.new(0.1)
	emitter.Lifetime = NumberRange.new(0.08, 0.15)
	emitter.Speed = NumberRange.new(18, 30)
	emitter.SpreadAngle = Vector2.new(18, 18)
	emitter.Drag = 6
	emitter.Enabled = false
	return emitter
end

local function makeSmokeEmitter(): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = "rbxasset://textures/particles/smoke_main.dds" -- engine placeholder
	emitter.Color = ColorSequence.new(COLOR_SMOKE)
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.2),
		NumberSequenceKeypoint.new(1, 2.6),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.45),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Lifetime = NumberRange.new(0.5, 0.9)
	emitter.Speed = NumberRange.new(8, 14)
	emitter.SpreadAngle = Vector2.new(12, 12)
	emitter.Drag = 3
	emitter.Enabled = false
	return emitter
end

local function makeSplashEmitter(): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = "rbxasset://textures/particles/sparkles_main.dds" -- engine placeholder
	emitter.Color = ColorSequence.new(COLOR_SPLASH)
	emitter.LightEmission = 0.4
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.7),
		NumberSequenceKeypoint.new(1, 1.8),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.25),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Lifetime = NumberRange.new(0.45, 0.8)
	emitter.Speed = NumberRange.new(16, 28)
	emitter.SpreadAngle = Vector2.new(35, 35)
	emitter.Acceleration = Vector3.new(0, -70, 0) -- spray falls back into the sea
	emitter.Drag = 3
	emitter.Enabled = false
	return emitter
end

local function makeSplinterEmitter(): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = "rbxasset://textures/particles/sparkles_main.dds" -- engine placeholder
	emitter.Color = ColorSequence.new(COLOR_SPLINTER)
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.5),
		NumberSequenceKeypoint.new(1, 0.9),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Lifetime = NumberRange.new(0.4, 0.8)
	emitter.Speed = NumberRange.new(12, 22)
	emitter.SpreadAngle = Vector2.new(40, 40)
	emitter.Acceleration = Vector3.new(0, -90, 0) -- chips drop
	emitter.Drag = 2
	emitter.Enabled = false
	return emitter
end

local function makeHullSmoke(): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "HullDamageSmoke"
	emitter.Texture = "rbxasset://textures/particles/smoke_main.dds" -- engine placeholder
	emitter.Color = ColorSequence.new(COLOR_HULL_SMOKE)
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.4),
		NumberSequenceKeypoint.new(1, 3.2),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.55),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Lifetime = NumberRange.new(1.4, 2.2)
	emitter.Speed = NumberRange.new(3, 6)
	emitter.SpreadAngle = Vector2.new(20, 20)
	emitter.Acceleration = Vector3.new(0, 4, 0) -- slow rise off the deck
	emitter.Rate = HULL_SMOKE_RATE
	emitter.Enabled = false -- flipped by the hullHp watcher in enterAboard
	return emitter
end

--------------------------------------------------------------------
-- Fire juice + impact VFX (DIGEST-vfx-method combat timeline: every effect
-- below has an explicit bounded lifetime and a cleanup stage)
--------------------------------------------------------------------

-- Local muzzle burst at the boat's CannonMount: flash + smoke bursts, a
-- billboard flash pop, and a brief PointLight — all inside one Attachment
-- holder pinned to the mount's Muzzle, Debris-bounded (a boat despawn mid-
-- burst cleans the holder with the mount).
local function muzzleBurstLocal(): ()
	local boat = gunnerBoat
	if boat == nil then
		return
	end
	local mount = findCannonMount(boat)
	if mount == nil then
		return
	end
	local holder = Instance.new("Attachment")
	holder.Name = "CombatMuzzleBurst"
	-- M2.1 housekeeping (M2-BUILD-STATE known gap "muzzleBurstLocal never
	-- parented"): parent to the mount BEFORE the WorldPosition writes. On an
	-- unparented Attachment the WorldPosition setter stores the raw vector as
	-- the local Position, so parenting afterwards would re-interpret that
	-- absolute vector as a mount-relative offset — roughly doubling the
	-- burst's world position — and the juice would render nowhere near the
	-- cannon. Parented first, WorldPosition resolves against the mount.
	holder.Parent = mount
	holder.WorldPosition = mount.Position
	local muzzle = mount:FindFirstChild("Muzzle")
	if muzzle ~= nil and muzzle:IsA("Attachment") then
		holder.WorldPosition = muzzle.WorldPosition
	end
	VfxController.playCannonFire(holder.WorldPosition)
	CameraController.cannonRecoil()

	local flash = makeFlashEmitter()
	flash.Parent = holder
	flash:Emit(FLASH_PARTICLE_COUNT)
	local smoke = makeSmokeEmitter()
	smoke.Parent = holder
	smoke:Emit(SMOKE_PARTICLE_COUNT)

	-- Billboard flash: screen-facing gold pop (zero assets: a rounded frame).
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "CombatMuzzleFlash"
	billboard.Adornee = holder
	billboard.Size = UDim2.fromOffset(64, 64)
	billboard.LightInfluence = 0
	local flashFrame = Instance.new("Frame")
	flashFrame.Size = UDim2.fromScale(1, 1)
	flashFrame.BackgroundColor3 = COLOR_FLASH
	flashFrame.BackgroundTransparency = 0.1
	flashFrame.BorderSizePixel = 0
	makeCorner(flashFrame, 32)
	flashFrame.Parent = billboard
	billboard.Parent = holder
	TweenService:Create(
		flashFrame,
		TweenInfo.new(FLASH_BILLBOARD_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Size = UDim2.fromScale(1.8, 1.8), BackgroundTransparency = 1 }
	):Play()
	Debris:AddItem(billboard, FLASH_BILLBOARD_TIME + 0.05)

	local light = Instance.new("PointLight")
	light.Brightness = 3
	light.Range = 14
	light.Color = COLOR_FLASH
	light.Parent = holder
	Debris:AddItem(light, FLASH_LIGHT_TIME)
	Debris:AddItem(holder, MUZZLE_BURST_LIFETIME)
end

-- CannonHit impact VFX at the hit position. Splash kinds get a foam burst;
-- hull kinds (direct/pirate/tentacle) get wood chips + a smoke puff. Bounded
-- counts + a Debris-bounded holder — nothing lingers.
local function spawnImpactFx(position: Vector3, kind: string): ()
	local folder = fxFolder
	if folder == nil then
		return
	end
	local camera = workspace.CurrentCamera
	if camera ~= nil and (camera.CFrame.Position - position).Magnitude > IMPACT_MAX_DISTANCE then
		return -- too far to read: skip the burst entirely (mobile budget)
	end

	local holder = Instance.new("Part")
	holder.Name = "CombatImpactFx"
	holder.Size = Vector3.one
	holder.Transparency = 1
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	holder.CFrame = CFrame.new(position)
	holder.Parent = folder

	if kind == "splash" then
		local splash = makeSplashEmitter()
		splash.Parent = holder
		splash:Emit(SPLASH_PARTICLE_COUNT)
	else
		-- "direct" / "pirate" / "tentacle": wood chips + smoke.
		local splinter = makeSplinterEmitter()
		splinter.Parent = holder
		splinter:Emit(SPLINTER_PARTICLE_COUNT)
		local smoke = makeSmokeEmitter()
		smoke.Parent = holder
		smoke:Emit(SMOKE_PARTICLE_COUNT)
	end
	Debris:AddItem(holder, IMPACT_FX_LIFETIME)
end

-- P8 floating damage number (DIGEST-ui-references): outlined bold text on a
-- BillboardGui, scale-pop + rise + fade, bounded lifetime.
local function spawnDamagePopup(position: Vector3, damage: number, kind: string): ()
	local folder = fxFolder
	if folder == nil then
		return
	end
	local camera = workspace.CurrentCamera
	if camera ~= nil and (camera.CFrame.Position - position).Magnitude > IMPACT_MAX_DISTANCE then
		return
	end
	local tint = if kind == "pirate"
		then COLOR_CORAL -- your hull took the hit
		elseif kind == "splash" then COLOR_SPLASH
		elseif kind == "tentacle" then COLOR_TENTACLE
		else COLOR_GOLD

	local holder = Instance.new("Part")
	holder.Name = "CombatDamagePopup"
	holder.Size = Vector3.one
	holder.Transparency = 1
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	holder.CFrame = CFrame.new(position)
	holder.Parent = folder

	local billboard = Instance.new("BillboardGui")
	billboard.Name = "DamagePopup"
	billboard.Adornee = holder
	billboard.Size = UDim2.fromOffset(120, 36)
	billboard.StudsOffset = Vector3.new(0, 2.5, 0)
	billboard.LightInfluence = 0
	billboard.MaxDistance = IMPACT_MAX_DISTANCE

	local label = Instance.new("TextLabel")
	label.Name = "DamageValue"
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextSize = 22
	label.TextColor3 = tint
	label.Text = string.format("-%d", math.floor(damage + 0.5))
	local stroke = Instance.new("UIStroke")
	stroke.Color = COLOR_OUTLINE
	stroke.Thickness = 2
	stroke.Parent = label
	label.Parent = billboard
	billboard.Parent = holder

	TweenService:Create(
		label,
		TweenInfo.new(0.12, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ TextSize = 28 } -- P8 scale-pop
	):Play()
	TweenService:Create(
		billboard,
		TweenInfo.new(POPUP_LIFETIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ StudsOffset = Vector3.new(0, 6, 0) }
	):Play()
	TweenService:Create(
		label,
		TweenInfo.new(0.25, Enum.EasingStyle.Linear, Enum.EasingDirection.In, 0, false, POPUP_LIFETIME - 0.3),
		{ TextTransparency = 1 }
	):Play()
	task.delay(POPUP_LIFETIME, function()
		if holder.Parent ~= nil then
			holder:Destroy()
		end
	end)
	Debris:AddItem(holder, POPUP_LIFETIME + 0.4) -- failsafe bound
end

--------------------------------------------------------------------
-- Aim clamp mirror (honest feedback): the server clamps the fired yaw into
-- ±CANNON.maxArcDeg around the GunnerSeat's LookVector (CombatService
-- .clampAim, CombatService/init.luau:462), then raises the shot to its
-- fixed 18° muzzle elevation (CombatService/init.luau:79). Only the yaw is
-- player-controlled, so the client mirrors exactly the yaw clamp (including
-- the degenerate-aim reject) and renders the result.
--------------------------------------------------------------------

-- Returns the clamped bearing in degrees (negative = left of the boat's
-- forward) plus whether the raw camera bearing was outside the arc.
local function clampBearingClient(aim: Vector3): (number, boolean)
	local seat = gunnerSeat
	if seat == nil then
		return 0, false
	end
	-- Stern-facing axis: GunnerSeat faces the bow; cannon fires aft (§6.2, matching CombatService.clampAim).
	local forward = -seat.CFrame.LookVector
	local flatForward = Vector3.new(forward.X, 0, forward.Z)
	local flatAim = Vector3.new(aim.X, 0, aim.Z)
	if flatForward.Magnitude < 1e-3 or flatAim.Magnitude < 1e-3 then
		return 0, false -- keeled-vertical boat or straight-up aim: mirror the reject
	end
	flatForward = flatForward.Unit
	flatAim = flatAim.Unit
	local angle = math.atan2(flatForward:Cross(flatAim).Y, flatForward:Dot(flatAim))
	local maxArc = math.rad(CANNON.maxArcDeg)
	local clamped = math.clamp(angle, -maxArc, maxArc)
	return math.deg(clamped), math.abs(angle) > maxArc
end

--------------------------------------------------------------------
-- GUI construction (parented to KrakenHud when it exists, SPEC-M2 §14.1)
--------------------------------------------------------------------

local function buildGui(): ScreenGui
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
	local existing = playerGui:FindFirstChild("KrakenHud")
	if existing ~= nil and existing:IsA("ScreenGui") then
		return existing :: ScreenGui -- shared HUD surface; NOT owned here
	end
	-- Fallback: HudController has not built its ScreenGui (yet) — own one so
	-- combat feedback still works; tracked in ownedInstances for cleanup.
	local stale = playerGui:FindFirstChild("KrakenCombatHud")
	if stale ~= nil then
		stale:Destroy() -- idempotent re-init
	end
	local combatGui = Instance.new("ScreenGui")
	combatGui.Name = "KrakenCombatHud"
	combatGui.ResetOnSpawn = false
	combatGui.IgnoreGuiInset = true
	combatGui.DisplayOrder = 11
	combatGui.Parent = playerGui
	table.insert(ownedInstances, combatGui)
	return combatGui
end

-- Center reticle: four ticks + a dot; tinted gold in-arc, coral when the
-- camera bearing is clamped (the honest "your shot will not go there" signal).
local function buildCrosshair(parent: ScreenGui): Frame
	local frame = Instance.new("Frame")
	frame.Name = "CannonCrosshair"
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Position = UDim2.fromScale(0.5, 0.5)
	frame.Size = UDim2.fromOffset(28, 28)
	frame.BackgroundTransparency = 1
	frame.Active = false -- display-only reticle (audit §4.1: zero fake UI)
	frame.Selectable = false
	frame.Visible = false

	local specs = {
		{ anchor = Vector2.new(0.5, 0), position = UDim2.fromScale(0.5, 0), size = UDim2.fromOffset(2, 8) },
		{ anchor = Vector2.new(0.5, 1), position = UDim2.fromScale(0.5, 1), size = UDim2.fromOffset(2, 8) },
		{ anchor = Vector2.new(0, 0.5), position = UDim2.fromScale(0, 0.5), size = UDim2.fromOffset(8, 2) },
		{ anchor = Vector2.new(1, 0.5), position = UDim2.fromScale(1, 0.5), size = UDim2.fromOffset(8, 2) },
	}
	for _, spec in specs do
		local tick = Instance.new("Frame")
		tick.AnchorPoint = spec.anchor
		tick.Position = spec.position
		tick.Size = spec.size
		tick.BackgroundColor3 = COLOR_GOLD
		tick.BorderSizePixel = 0
		tick.Active = false
		tick.Parent = frame
		table.insert(crosshairTicks, tick)
	end

	local dot = Instance.new("Frame")
	dot.Name = "CrosshairDot"
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Position = UDim2.fromScale(0.5, 0.5)
	dot.Size = UDim2.fromOffset(4, 4)
	dot.BackgroundColor3 = COLOR_GOLD
	dot.BorderSizePixel = 0
	dot.Active = false
	dot.Parent = frame

	frame.Parent = parent
	crosshairDot = dot
	return frame
end

-- Aim arc gauge: a slim capsule under the crosshair. The edge ticks are the
-- ±CANNON.maxArcDeg clamp limits, the bright notch is the boat's forward, and
-- the needle sits at the camera's (clamped) bearing — display-only.
local function buildArcGauge(parent: ScreenGui): (Frame, Frame)
	local frame = Instance.new("Frame")
	frame.Name = "AimArcGauge"
	frame.AnchorPoint = Vector2.new(0.5, 0)
	frame.Position = UDim2.new(0.5, 0, 0.5, 44)
	frame.Size = UDim2.fromOffset(ARC_WIDTH, 18)
	frame.BackgroundColor3 = COLOR_PANEL
	frame.BackgroundTransparency = 0.3
	frame.Active = false
	frame.Selectable = false
	frame.Visible = false
	makeCorner(frame, 9)

	local edgePositions = {
		UDim2.new(0, 5, 0.5, 0),
		UDim2.new(1, -6, 0.5, 0),
	}
	for _, position in edgePositions do
		local edge = Instance.new("Frame")
		edge.AnchorPoint = Vector2.new(0.5, 0.5)
		edge.Position = position
		edge.Size = UDim2.fromOffset(2, 10)
		edge.BackgroundColor3 = COLOR_GOLD
		edge.BackgroundTransparency = 0.4
		edge.BorderSizePixel = 0
		edge.Active = false
		edge.Parent = frame
	end

	local notch = Instance.new("Frame")
	notch.Name = "ArcNotch"
	notch.AnchorPoint = Vector2.new(0.5, 0.5)
	notch.Position = UDim2.fromScale(0.5, 0.5)
	notch.Size = UDim2.fromOffset(2, 12)
	notch.BackgroundColor3 = COLOR_TEXT
	notch.BorderSizePixel = 0
	notch.Active = false
	notch.Parent = frame

	local needle = Instance.new("Frame")
	needle.Name = "ArcNeedle"
	needle.AnchorPoint = Vector2.new(0.5, 0.5)
	needle.Position = UDim2.fromScale(0.5, 0.5)
	needle.Size = UDim2.fromOffset(6, 18)
	needle.BackgroundColor3 = COLOR_GOLD
	needle.BorderSizePixel = 0
	needle.Active = false
	needle.Parent = frame

	frame.Parent = parent
	return frame, needle
end

-- Touch FIRE pill (DIGEST-ui-references P9 recipe): 64x64 px, bottom-right,
-- bottom edge above the bottom-25% thumb-safe zone (SPEC-M2 §14.1/§14.4 —
-- right rail, never the left steer zone).
local function buildFirePill(parent: ScreenGui): (Frame, TextButton, Frame)
	local shadow = Instance.new("Frame")
	shadow.Name = "FirePillShadow"
	shadow.AnchorPoint = Vector2.new(1, 1)
	shadow.Position = UDim2.new(1, -FIRE_BUTTON_MARGIN_X, 1 - THUMB_ZONE_FRACTION, -THUMB_SAFE_MARGIN + 3)
	shadow.Size = UDim2.fromOffset(FIRE_BUTTON_SIZE, FIRE_BUTTON_SIZE)
	shadow.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	shadow.BackgroundTransparency = 0.55
	shadow.BorderSizePixel = 0
	shadow.Active = false
	shadow.Visible = false
	makeCorner(shadow, FIRE_BUTTON_SIZE / 2)
	shadow.Parent = parent

	local button = Instance.new("TextButton")
	button.Name = "FireCannonButton"
	button.AnchorPoint = Vector2.new(1, 1)
	button.Position = UDim2.new(1, -FIRE_BUTTON_MARGIN_X, 1 - THUMB_ZONE_FRACTION, -THUMB_SAFE_MARGIN)
	button.Size = UDim2.fromOffset(FIRE_BUTTON_SIZE, FIRE_BUTTON_SIZE)
	button.BackgroundColor3 = COLOR_GOLD
	button.TextColor3 = COLOR_OUTLINE
	button.Font = Enum.Font.GothamBlack
	button.TextSize = 18
	button.Text = "FIRE"
	button.Active = true -- interactive: the tap fires FireCannon (zero fake UI)
	button.AutoButtonColor = true -- press feedback on touch (audit §4.1)
	button.Visible = false
	makeCorner(button, FIRE_BUTTON_SIZE / 2)
	local stroke = Instance.new("UIStroke")
	stroke.Color = COLOR_OUTLINE
	stroke.Thickness = 3
	stroke.Parent = button
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90 -- top highlight -> base (P9)
	gradient.Color = ColorSequence.new(Color3.fromRGB(255, 238, 160), Color3.fromRGB(240, 190, 60))
	gradient.Parent = button
	button.Parent = parent

	-- Reload strip (greybox bar form of SPEC-M2 §6.2's radial sweep): the
	-- honest cooldown state — full = ready, growing = reloading.
	local fill = Instance.new("Frame")
	fill.Name = "ReloadFill"
	fill.AnchorPoint = Vector2.new(0, 1)
	fill.Position = UDim2.new(0, 4, 1, -9)
	fill.Size = UDim2.fromOffset(0, 5)
	fill.BackgroundColor3 = COLOR_GOLD
	fill.BackgroundTransparency = 0.2
	fill.BorderSizePixel = 0
	fill.Visible = false
	makeCorner(fill, 2)
	fill.Parent = button

	return shadow, button, fill
end

--------------------------------------------------------------------
-- Banner (DIGEST-ui-references P2 objective capsule, SPEC-M2 §8.5): one at
-- a time (latest wins), non-blocking, below HudController's waypoint strip
-- (which occupies y 8..40, HudController/init.luau:644-645).
--------------------------------------------------------------------

local function showBanner(text: string, accent: Color3, background: Color3, holdTime: number): ()
	local screenGui = gui
	if screenGui == nil then
		return
	end
	if bannerFrame ~= nil then
		bannerFrame:Destroy() -- latest wins
		bannerFrame = nil
	end

	local frame = Instance.new("Frame")
	frame.Name = "CombatBanner"
	frame.AnchorPoint = Vector2.new(0.5, 0)
	frame.Position = UDim2.new(0.5, 0, 0, BANNER_TOP_Y)
	frame.Size = UDim2.fromOffset(BANNER_WIDTH, BANNER_HEIGHT)
	frame.BackgroundColor3 = background
	frame.BackgroundTransparency = 1
	frame.Active = false -- display-only banner, never styled as a button
	frame.Selectable = false
	makeCorner(frame, 12)

	local accentBar = Instance.new("Frame")
	accentBar.Name = "BannerAccent"
	accentBar.AnchorPoint = Vector2.new(0, 0.5)
	accentBar.Position = UDim2.new(0, 8, 0.5, 0)
	accentBar.Size = UDim2.new(0, 5, 1, -12)
	accentBar.BackgroundColor3 = accent
	accentBar.BackgroundTransparency = 1
	accentBar.BorderSizePixel = 0
	makeCorner(accentBar, 2)
	accentBar.Parent = frame

	local label = Instance.new("TextLabel")
	label.Name = "BannerText"
	label.Position = UDim2.fromOffset(20, 0)
	label.Size = UDim2.new(1, -28, 1, 0)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextSize = 19
	label.TextColor3 = COLOR_TEXT
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.Text = text
	label.TextTransparency = 1
	label.Active = false
	label.Selectable = false
	label.Parent = frame

	frame.Parent = screenGui
	bannerFrame = frame

	-- Fade in, hold, fade out; a newer banner replaces this one at any point.
	TweenService:Create(frame, TweenInfo.new(BANNER_FADE_TIME), { BackgroundTransparency = 0.15 }):Play()
	TweenService:Create(accentBar, TweenInfo.new(BANNER_FADE_TIME), { BackgroundTransparency = 0 }):Play()
	TweenService:Create(label, TweenInfo.new(BANNER_FADE_TIME), { TextTransparency = 0 }):Play()

	task.delay(holdTime, function()
		if bannerFrame ~= frame or frame.Parent == nil then
			return -- replaced or HUD torn down
		end
		TweenService:Create(frame, TweenInfo.new(BANNER_FADE_TIME), { BackgroundTransparency = 1 }):Play()
		TweenService:Create(accentBar, TweenInfo.new(BANNER_FADE_TIME), { BackgroundTransparency = 1 }):Play()
		TweenService:Create(label, TweenInfo.new(BANNER_FADE_TIME), { TextTransparency = 1 }):Play()
		task.delay(BANNER_FADE_TIME, function()
			if bannerFrame == frame then
				bannerFrame = nil
			end
			if frame.Parent ~= nil then
				frame:Destroy()
			end
		end)
	end)
end

--------------------------------------------------------------------
-- Fire path + juice (SPEC-M2 §6.2/§6.6)
--------------------------------------------------------------------

local function pulseReloadStrip(): ()
	local fill = reloadFill
	if fill == nil then
		return
	end
	fill.BackgroundColor3 = COLOR_CORAL -- press-during-cooldown response
	task.delay(0.15, function()
		if fill.Parent ~= nil then
			fill.BackgroundColor3 = COLOR_GOLD
		end
	end)
end

local function playBoom(): ()
	local boom = boomSound
	if boom == nil then
		return
	end
	boom.PlaybackSpeed = 1 + rng:NextNumber(-0.08, 0.08) -- AUDIO-PACK §2.2 combat jitter
	boom:Play()
end

-- The one fire path for every platform. Sends the RAW camera look — the
-- server clamps into the arc (PROTOCOL §5.1); the mirrored clamp only feeds
-- the HUD, never the payload.
local function tryFire(): ()
	local remote = fireCannonRemote
	if gunnerSeat == nil or remote == nil then
		return
	end
	local now = os.clock()
	if now - lastFireAt < CANNON.cooldown then
		pulseReloadStrip() -- audit §4.1: a tappable-looking control responds
		return
	end
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	local aim = camera.CFrame.LookVector
	if aim.Magnitude < 1e-3 then
		return
	end
	lastFireAt = now
	remote:FireServer(aim)

	-- Juice (SPEC-M2 §6.6): recoil shake + local muzzle burst + boom. The
	-- server's own flash/smoke burst and 3D boom replicate independently —
	-- this layer is the shooter's zero-latency feedback.
	shakeTimeLeft = SHAKE_DURATION
	shakeSeed = rng:NextNumber(0, math.pi * 2)
	muzzleBurstLocal()
	playBoom()
end

-- Desktop fire input (SPEC-M2 §6.2): left-click or F while seated. The
-- gameProcessed guard keeps clicks/taps on HUD elements (including the FIRE
-- pill) from double-firing.
local function onFireInputBegan(input: InputObject, gameProcessed: boolean): ()
	if gameProcessed then
		return
	end
	local isFireClick = input.UserInputType == Enum.UserInputType.MouseButton1
	local isFireKey = input.UserInputType == Enum.UserInputType.Keyboard and input.KeyCode == Enum.KeyCode.F
	if isFireClick or isFireKey then
		tryFire()
	end
end

-- Camera recoil (bound ABOVE the default camera step so the offset sticks);
-- writes nothing while the shake has decayed to zero.
local function applyRecoil(dt: number): ()
	if shakeTimeLeft <= 0 then
		return
	end
	shakeTimeLeft -= dt
	local falloff = math.clamp(shakeTimeLeft / SHAKE_DURATION, 0, 1) ^ 2
	local clock = os.clock()
	local pitch = math.rad(SHAKE_PITCH_DEG * falloff) * math.sin(clock * 17 + shakeSeed)
	local yaw = math.rad(SHAKE_YAW_DEG * falloff) * math.sin(clock * 23 + shakeSeed * 1.7)
	local roll = math.rad(SHAKE_ROLL_DEG * falloff) * math.sin(clock * 29 + shakeSeed * 2.3)
	local camera = workspace.CurrentCamera
	if camera ~= nil then
		camera.CFrame = camera.CFrame * CFrame.Angles(pitch, yaw, roll)
	end
end

-- Per-frame gunner HUD: crosshair tint by clamp state, arc needle position,
-- reload strip fill. Connected only while gunner mode is live.
local function updateGunnerHud(): ()
	local cross = crosshairFrame
	local gauge = arcGauge
	local needle = arcNeedle
	if cross == nil or gauge == nil or needle == nil then
		return
	end
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end

	local bearingDeg, wasClamped = clampBearingClient(camera.CFrame.LookVector)
	local tint = if wasClamped then COLOR_CORAL else COLOR_GOLD
	for _, tick in crosshairTicks do
		tick.BackgroundColor3 = tint
	end
	local dot = crosshairDot
	if dot ~= nil then
		dot.BackgroundColor3 = tint
	end
	needle.BackgroundColor3 = tint

	-- Needle maps the CLAMPED bearing across the bar; pinning at an edge with
	-- the coral tint is the "your shot fires along the arc edge" signal.
	local arcFraction = 0.5 + math.clamp(bearingDeg / CANNON.maxArcDeg, -1, 1) * 0.5
	needle.Position = UDim2.fromScale(arcFraction, 0.5)

	local fill = reloadFill
	if fill ~= nil then
		local reloadFraction = math.clamp((os.clock() - lastFireAt) / CANNON.cooldown, 0, 1)
		fill.Visible = reloadFraction < 1
		fill.Size = UDim2.new(reloadFraction, -8, 0, 5)
	end
end

--------------------------------------------------------------------
-- Seat watching: gunner mode + hull damage smoke, driven by
-- Humanoid.SeatPart changes (the ask's Occupant/seat watchers)
--------------------------------------------------------------------

local function leaveAboard(): ()
	for _, conn in aboardConnections do
		conn:Disconnect()
	end
	aboardConnections = {}
	if hullSmoke ~= nil then
		hullSmoke:Destroy() -- cleanup on unseat/death (the ask)
		hullSmoke = nil
	end
	aboardHull = nil
end

local function enterAboard(boat: Model): ()
	local hullInstance = boat:FindFirstChild("Hull")
	if hullInstance == nil or not hullInstance:IsA("BasePart") then
		return -- not a contract boat; nothing to smoke
	end
	if aboardHull == hullInstance then
		return -- already watching this hull (driver <-> gunner seat swaps)
	end
	leaveAboard()
	local hull = hullInstance :: BasePart
	aboardHull = hull

	local smoke = makeHullSmoke()
	smoke.Parent = hull
	hullSmoke = smoke

	-- hullHp < 50% of maxHp -> smoke on; repaired back over 50% -> off.
	local function refresh(): ()
		local emitter = hullSmoke
		if emitter == nil or emitter.Parent == nil then
			return
		end
		local hp = hull:GetAttribute("hullHp")
		local maxHp = hull:GetAttribute("maxHp")
		if typeof(hp) ~= "number" or typeof(maxHp) ~= "number" or maxHp <= 0 then
			emitter.Enabled = false
			return
		end
		emitter.Enabled = hp < maxHp * HULL_SMOKE_FRACTION
	end
	table.insert(aboardConnections, hull:GetAttributeChangedSignal("hullHp"):Connect(refresh))
	table.insert(aboardConnections, hull:GetAttributeChangedSignal("maxHp"):Connect(refresh))
	refresh()
end

local function leaveGunnerMode(): ()
	for _, conn in gunnerConnections do
		conn:Disconnect()
	end
	gunnerConnections = {}
	if recoilBound then
		RunService:UnbindFromRenderStep(RECOIL_BIND_NAME)
		recoilBound = false
	end
	if boomSound ~= nil then
		boomSound:Destroy()
		boomSound = nil
	end
	if crosshairFrame ~= nil then
		crosshairFrame.Visible = false
	end
	if arcGauge ~= nil then
		arcGauge.Visible = false
	end
	if fireButton ~= nil then
		fireButton.Visible = false
	end
	if fireShadow ~= nil then
		fireShadow.Visible = false
	end
	gunnerSeat = nil
	gunnerBoat = nil
	shakeTimeLeft = 0
end

local function enterGunnerMode(seat: VehicleSeat, boat: Model): ()
	if gunnerSeat == seat then
		return
	end
	leaveGunnerMode()
	gunnerSeat = seat
	gunnerBoat = boat
	lastFireAt = -math.huge -- cannon ready on sit

	if crosshairFrame ~= nil then
		crosshairFrame.Visible = true
	end
	if arcGauge ~= nil then
		arcGauge.Visible = true
	end
	local touch = UserInputService.TouchEnabled
	if fireButton ~= nil then
		fireButton.Visible = touch -- the FIRE pill is the touch fire path
	end
	if fireShadow ~= nil then
		fireShadow.Visible = touch
	end

	-- 3D boom on the mount (AUDIO-PACK §2.3: combat_cannon_boom placement).
	local mount = findCannonMount(boat)
	if mount ~= nil then
		local boom = Instance.new("Sound")
		boom.Name = "CannonBoomLocal"
		boom.SoundId = SOUND_CANNON_BOOM
		boom.Volume = 1
		boom.RollOffMode = Enum.RollOffMode.InverseTapered
		boom.RollOffMinDistance = 50
		boom.RollOffMaxDistance = 700
		boom.Parent = mount
		boomSound = boom
	end

	if not recoilBound then
		RunService:BindToRenderStep(RECOIL_BIND_NAME, Enum.RenderPriority.Camera.Value + 1, applyRecoil)
		recoilBound = true
	end
	table.insert(gunnerConnections, RunService.RenderStepped:Connect(updateGunnerHud))
	table.insert(gunnerConnections, UserInputService.InputBegan:Connect(onFireInputBegan))
end

local function updateSeatState(): ()
	local player = Players.LocalPlayer
	local character = player.Character
	local humanoidInstance = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	local humanoid = humanoidInstance :: Humanoid?
	local seatInstance = if humanoid ~= nil then humanoid.SeatPart else nil
	local seat: VehicleSeat? = nil
	local boat: Model? = nil
	if seatInstance ~= nil and seatInstance:IsA("VehicleSeat") then
		seat = seatInstance
		boat = findPlayerBoat(seat)
	end

	-- Hull smoke follows ANY seat in a player boat (driver or gunner both
	-- need to read their hull damage).
	if boat ~= nil then
		enterAboard(boat)
	else
		leaveAboard()
	end

	-- Gunner mode binds to the GunnerSeat only (SPEC-M2 §6.1), and only when
	-- FireCannon exists — a crosshair with no fire path would be fake UI.
	if seat ~= nil and boat ~= nil and seat.Name == GUNNER_SEAT_NAME and fireCannonRemote ~= nil then
		enterGunnerMode(seat, boat)
	else
		leaveGunnerMode()
	end
end

--------------------------------------------------------------------
-- Character lifecycle: rebind seat watchers per life; unseat/death cleanup
--------------------------------------------------------------------

local function clearCharacterWatchers(): ()
	for _, conn in characterConnections do
		conn:Disconnect()
	end
	characterConnections = {}
end

local function resetModes(): ()
	leaveGunnerMode()
	leaveAboard()
end

local function onCharacterDied(): ()
	resetModes()
end

local function onCharacterAdded(character: Model): ()
	clearCharacterWatchers()
	resetModes()
	local humanoidInstance = character:WaitForChild("Humanoid", 10)
	if humanoidInstance == nil or not humanoidInstance:IsA("Humanoid") then
		return
	end
	local humanoid = humanoidInstance :: Humanoid
	table.insert(characterConnections, humanoid:GetPropertyChangedSignal("SeatPart"):Connect(updateSeatState))
	table.insert(characterConnections, humanoid.Died:Connect(onCharacterDied))
	updateSeatState() -- in case the character was already seated when bound
end

local function onCharacterRemoving(): ()
	clearCharacterWatchers()
	resetModes()
end

--------------------------------------------------------------------
-- Remote handlers (payloads type-gated; malformed = ignored)
--------------------------------------------------------------------

local function onCannonHit(position: unknown, damage: unknown, kind: unknown): ()
	if typeof(position) ~= "Vector3" then
		return
	end
	if typeof(damage) ~= "number" or damage ~= damage or damage < 0 then
		return -- NaN guard: NaN fails every comparison (CombatService's rule)
	end
	if typeof(kind) ~= "string" then
		return
	end
	spawnImpactFx(position, kind)
	spawnDamagePopup(position, damage, kind)
	VfxController.playImpact(position, kind)
	CameraController.impactShake(position, if kind == "splash" then 1.0 else 2.2, 240)
	if kind == "pirate" then
		VfxController.flashDamageVignette(0.38)
	end
end

-- encounterType is a server-defined kind ("pirate" today); message is a
-- server-composed static string (CombatService/init.luau:1254-1256) —
-- nothing user-derived reaches this client unfiltered (SPEC-M2 §8.3).
local function onEncounterAlert(encounterType: unknown, message: unknown): ()
	if typeof(encounterType) ~= "string" or typeof(message) ~= "string" then
		return
	end
	local accent = if encounterType == "pirate" then COLOR_CORAL else COLOR_GOLD
	showBanner(message, accent, COLOR_PANEL, BANNER_HOLD_ALERT)
end

-- SPEC-M2 §8.5: server-wide kraken-kill banner — gold-on-teal, 8 s hold.
-- The text is TextService-filtered server-side before send (SPEC-M2 §8.3).
local function onKrakenBanner(text: unknown): ()
	if typeof(text) ~= "string" then
		return
	end
	showBanner(text, COLOR_GOLD, COLOR_TEAL, BANNER_HOLD_KRAKEN)
end

--------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------

-- Builds the combat layer and binds remotes. Idempotent: a second call is a
-- no-op. The client bootstrap (src/client/main.client.lua) should call this
-- once after HudController.init().
function CombatController.init(): ()
	if initialized then
		return
	end
	initialized = true

	local player = Players.LocalPlayer
	if player == nil then
		initialized = false
		warn("[CombatController] no LocalPlayer — combat HUD not built")
		return
	end

	gui = buildGui()
	crosshairFrame = buildCrosshair(gui)
	arcGauge, arcNeedle = buildArcGauge(gui)
	fireShadow, fireButton, reloadFill = buildFirePill(gui)

	fxFolder = Instance.new("Folder")
	fxFolder.Name = "CombatFxClient"
	fxFolder.Parent = workspace
	table.insert(ownedInstances, fxFolder)

	-- Remotes (CONTRACT §4: created only by main.server.lua; bounded waits —
	-- each missing remote degrades exactly its own path).
	local fireCannon = waitForRemote("FireCannon")

	-- Non-blocking KrakenState listener for 4-layer AoE telegraphs
	task.spawn(function()
		local remotes = ReplicatedStorage:FindFirstChild("Remotes") or ReplicatedStorage:WaitForChild("Remotes", 10)
		if remotes == nil then
			return
		end
		local ks = remotes:FindFirstChild("KrakenState") or remotes:WaitForChild("KrakenState", 10)
		if ks ~= nil and ks:IsA("RemoteEvent") then
			table.insert(
				connections,
				ks.OnClientEvent:Connect(function(payload: any)
					if type(payload) ~= "table" then
						return
					end
					if payload.active == false or payload.phase == "released" or payload.phase == "defeated" then
						VfxController.clearTelegraphs()
					elseif
						payload.phase == "telegraph"
						and typeof(payload.center) == "Vector3"
						and type(payload.radius) == "number"
					then
						local dur = if type(payload.duration) == "number" then payload.duration else 1.4
						local startedAt = if type(payload.startsAt) == "number" then payload.startsAt else nil
						VfxController.showTelegraph(payload.center, payload.radius, dur, startedAt)
					end
				end)
			)
		end
	end)
	local cannonHit = waitForRemote("CannonHit")
	local encounterAlert = waitForRemote("EncounterAlert")
	local krakenBanner = waitForRemote("KrakenBanner")
	fireCannonRemote = fireCannon
	if fireCannon == nil then
		warn("[CombatController] FireCannon missing — gunner mode disabled (no fake combat UI will be shown)")
	end
	if cannonHit ~= nil then
		table.insert(connections, cannonHit.OnClientEvent:Connect(onCannonHit))
	end
	if encounterAlert ~= nil then
		table.insert(connections, encounterAlert.OnClientEvent:Connect(onEncounterAlert))
	end
	if krakenBanner ~= nil then
		table.insert(connections, krakenBanner.OnClientEvent:Connect(onKrakenBanner))
	end

	-- Touch fire path (desktop uses click/F, bound with gunner mode).
	local button = fireButton
	if button ~= nil then
		table.insert(connections, button.Activated:Connect(tryFire))
	end

	-- Seat watching (gunner mode + hull smoke) via Humanoid.SeatPart.
	local character = player.Character
	if character ~= nil then
		onCharacterAdded(character)
	end
	table.insert(connections, player.CharacterAdded:Connect(onCharacterAdded))
	table.insert(connections, player.CharacterRemoving:Connect(onCharacterRemoving))

	print("[CombatController] combat layer built; gunner mode on GunnerSeat, banners + impact VFX bound")
end

-- Tears the combat layer down (disconnects, unbinds the recoil step, destroys
-- owned instances). The shared KrakenHud surface, when borrowed, is left to
-- HudController.
function CombatController.destroy(): ()
	clearCharacterWatchers()
	resetModes()
	for _, conn in connections do
		conn:Disconnect()
	end
	connections = {}
	-- Explicit element teardown: when the elements live under the BORROWED
	-- KrakenHud they are not in ownedInstances, so destroying them here is
	-- the only cleanup (Destroy is idempotent when the fallback gui owns them).
	local banner = bannerFrame
	if banner ~= nil then
		banner:Destroy()
	end
	local cross = crosshairFrame
	if cross ~= nil then
		cross:Destroy() -- ticks + dot die with it
	end
	local gauge = arcGauge
	if gauge ~= nil then
		gauge:Destroy() -- needle dies with it
	end
	local shadow = fireShadow
	if shadow ~= nil then
		shadow:Destroy()
	end
	local button = fireButton
	if button ~= nil then
		button:Destroy() -- reload strip dies with it
	end
	for _, inst in ownedInstances do
		inst:Destroy()
	end
	ownedInstances = {}
	gui = nil
	crosshairFrame = nil
	crosshairTicks = {}
	crosshairDot = nil
	arcGauge = nil
	arcNeedle = nil
	fireShadow = nil
	fireButton = nil
	reloadFill = nil
	bannerFrame = nil
	fxFolder = nil
	fireCannonRemote = nil
	initialized = false
end

return CombatController
