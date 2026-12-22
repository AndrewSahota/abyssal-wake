--!strict
-- MathUtil — pure scalar-math helpers shared by gameplay systems (work
-- packet WP-01-PILOT, claim C-24, 2026-11-16). Dependency-free and frozen
-- like the other Shared leaf modules: no services, no instances, no
-- requires — every function is a total, side-effect-free scalar transform,
-- so it is directly unit-testable under Lune and safe to require from
-- client, server, and sim tooling alike.
--
-- Contract (WP-01-PILOT §2/§3 — the exported signature is frozen):
--   clamp            clamps value into [min, max]; errors on min > max.
--   lerp             linear interpolation a + (b - a) * t; t may
--                    extrapolate outside [0, 1].
--   roundTo          rounds to `decimals` places via the 10^decimals scale
--                    factor; decimals <= 0 delegates to math.round.
--   deadzone         collapses |value| <= threshold to 0; errors on a
--                    negative threshold.
--   angleDifference  shortest signed (a - b) arc in radians, normalized
--                    into [-math.pi, math.pi].
--   mapRange         rescales value from [inMin, inMax] to [outMin, outMax]
--                    WITHOUT clamping; a degenerate input range
--                    (inMin == inMax) yields outMin.

export type MathUtil = {
	clamp: (value: number, min: number, max: number) -> number,
	lerp: (a: number, b: number, t: number) -> number,
	roundTo: (value: number, decimals: number) -> number,
	deadzone: (value: number, threshold: number) -> number,
	angleDifference: (a: number, b: number) -> number,
	mapRange: (value: number, inMin: number, inMax: number, outMin: number, outMax: number) -> number,
}

local MathUtil: MathUtil = {}

function MathUtil.clamp(value: number, min: number, max: number): number
	assert(min <= max, "MathUtil.clamp: min must be <= max")
	if value < min then
		return min
	elseif value > max then
		return max
	end
	return value
end

function MathUtil.lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

function MathUtil.roundTo(value: number, decimals: number): number
	if decimals <= 0 then
		return math.round(value)
	end
	local factor = 10 ^ decimals
	return math.round(value * factor) / factor
end

function MathUtil.deadzone(value: number, threshold: number): number
	assert(threshold >= 0, "MathUtil.deadzone: threshold must be >= 0")
	if math.abs(value) <= threshold then
		return 0
	end
	return value
end

function MathUtil.angleDifference(a: number, b: number): number
	-- Lua's % is floored division, so the raw remainder is already in
	-- [0, 2pi); folding the upper half down leaves (-pi, pi], which sits
	-- inside the [-pi, pi] contract (a half-turn normalizes to +pi).
	local diff = (a - b) % (2 * math.pi)
	if diff > math.pi then
		diff -= 2 * math.pi
	end
	return diff
end

function MathUtil.mapRange(value: number, inMin: number, inMax: number, outMin: number, outMax: number): number
	if inMax == inMin then
		return outMin
	end
	return outMin + (value - inMin) * (outMax - outMin) / (inMax - inMin)
end

table.freeze(MathUtil)
return MathUtil
