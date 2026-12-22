--!strict
-- CameraController — Spring-damped camera feel for Kraken Seas.
-- Provides:
--   * Damped harmonic recoil & impact shake (replaces raw random jitter)
--   * Speed-reactive sailing FOV (+6..10 deg at top speed)
--   * Subtle wave horizon roll when aboard a tagged PlayerBoat
-- Always degrades cleanly under headless Lune tests (no hard RunService/Workspace errors).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local CameraController = {}

--------------------------------------------------------------------
-- Tunables
--------------------------------------------------------------------
local BIND_NAME = "KrakenCameraController"
local BASE_FOV = 70
local MAX_SPEED_FOV_BOOST = 9.0 -- degrees added at peak cruising speed
local SPEED_FOR_MAX_FOV = 160 -- studs/s
local FOV_LERP_RATE = 4.5
local WAVE_ROLL_AMPLITUDE_DEG = 1.35 -- subtle sea swell roll
local WAVE_ROLL_FREQ = 0.95 -- rad/s
local SPRING_STIFFNESS = 180 -- shake spring k
local SPRING_DAMPING = 18 -- shake spring c (near-critical for snappy settle)
local MAX_SHAKE_DEG = 6.0
local PLAYER_BOAT_TAG = "PlayerBoat"

--------------------------------------------------------------------
-- State
--------------------------------------------------------------------
local initialized = false
local bound = false
local rng = Random.new()

-- Angular spring state (degrees: pitch, yaw, roll)
local shakePos = Vector3.zero
local shakeVel = Vector3.zero
local currentFov = BASE_FOV
local elapsed = 0

local function findAboardBoat(): Model?
	local player = Players.LocalPlayer
	local char = if player ~= nil then player.Character else nil
	local hum = if char ~= nil then char:FindFirstChildOfClass("Humanoid") else nil
	if hum == nil or not hum:IsA("Humanoid") then
		return nil
	end
	local seat = hum.SeatPart
	if seat == nil then
		return nil
	end
	local cur: Instance? = seat
	while cur ~= nil do
		if cur:IsA("Model") and CollectionService:HasTag(cur, PLAYER_BOAT_TAG) then
			return cur :: Model
		end
		cur = cur.Parent
	end
	return nil
end

local function onRenderStep(dt: number)
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	local clampedDt = math.min(dt, 0.05)
	elapsed += clampedDt

	-- 1. Advance angular spring shake (semi-implicit Euler)
	local accel = -SPRING_STIFFNESS * shakePos - SPRING_DAMPING * shakeVel
	shakeVel += accel * clampedDt
	shakePos += shakeVel * clampedDt
	if shakePos.Magnitude < 0.005 and shakeVel.Magnitude < 0.01 then
		shakePos = Vector3.zero
		shakeVel = Vector3.zero
	end

	-- 2. Sailing FOV boost + subtle wave horizon roll
	local targetFov = BASE_FOV
	local waveRollDeg = 0
	local boat = findAboardBoat()
	if boat ~= nil then
		local root = boat.PrimaryPart or boat:FindFirstChildWhichIsA("BasePart")
		if root ~= nil then
			local v = root.AssemblyLinearVelocity
			local horizSpeed = math.sqrt(v.X * v.X + v.Z * v.Z)
			local attrMaxSpeed = boat:GetAttribute("EffectiveMaxSpeed")
			local denom = if type(attrMaxSpeed) == "number" and attrMaxSpeed > 1
				then attrMaxSpeed
				else SPEED_FOR_MAX_FOV
			local speedAlpha = math.clamp(horizSpeed / denom, 0, 1)
			targetFov = BASE_FOV + MAX_SPEED_FOV_BOOST * speedAlpha
			waveRollDeg = math.sin(elapsed * WAVE_ROLL_FREQ) * WAVE_ROLL_AMPLITUDE_DEG * (0.4 + 0.6 * speedAlpha)
		end
	end

	currentFov += (targetFov - currentFov) * math.clamp(clampedDt * FOV_LERP_RATE, 0, 1)
	camera.FieldOfView = currentFov

	-- 3. Apply composed angular offset after default camera update
	local totalPitch = math.clamp(shakePos.X, -MAX_SHAKE_DEG, MAX_SHAKE_DEG)
	local totalYaw = math.clamp(shakePos.Y, -MAX_SHAKE_DEG, MAX_SHAKE_DEG)
	local totalRoll = math.clamp(shakePos.Z + waveRollDeg, -MAX_SHAKE_DEG, MAX_SHAKE_DEG)
	if math.abs(totalPitch) > 0.001 or math.abs(totalYaw) > 0.001 or math.abs(totalRoll) > 0.001 then
		camera.CFrame = camera.CFrame * CFrame.Angles(math.rad(totalPitch), math.rad(totalYaw), math.rad(totalRoll))
	end
end

--------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------

--- Adds a directional spring impulse shake (e.g. cannon recoil kicks pitch up).
function CameraController.addShake(pitchDeg: number, yawDeg: number?, rollDeg: number?)
	local jYaw = if yawDeg ~= nil then yawDeg else rng:NextNumber(-1, 1) * math.abs(pitchDeg) * 0.45
	local jRoll = if rollDeg ~= nil then rollDeg else rng:NextNumber(-1, 1) * math.abs(pitchDeg) * 0.3
	shakeVel += Vector3.new(pitchDeg * 16, jYaw * 16, jRoll * 16)
end

--- Convenience wrapper for cannon fire recoil.
function CameraController.cannonRecoil()
	CameraController.addShake(1.65, rng:NextNumber(-0.75, 0.75), rng:NextNumber(-0.45, 0.45))
end

--- Convenience wrapper for radial impact / kraken slam shake attenuated by distance.
function CameraController.impactShake(worldPos: Vector3, intensity: number?, maxDistance: number?)
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	local dist = (camera.CFrame.Position - worldPos).Magnitude
	local maxDist = maxDistance or 220
	if dist >= maxDist then
		return
	end
	local falloff = (1 - dist / maxDist) ^ 1.5
	local mag = (intensity or 2.2) * falloff
	CameraController.addShake(
		rng:NextNumber(0.5, 1) * mag,
		rng:NextNumber(-1, 1) * mag * 0.8,
		rng:NextNumber(-1, 1) * mag * 0.6
	)
end

function CameraController.init()
	if initialized then
		return
	end
	initialized = true
	local ok = pcall(function()
		RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 1, onRenderStep)
		bound = true
	end)
	if not ok then
		bound = false
	end
end

function CameraController.destroy()
	if bound then
		pcall(function()
			RunService:UnbindFromRenderStep(BIND_NAME)
		end)
		bound = false
	end
	shakePos = Vector3.zero
	shakeVel = Vector3.zero
	currentFov = BASE_FOV
	initialized = false
end

return CameraController
