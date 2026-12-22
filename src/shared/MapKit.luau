--!strict
-- MapKit.luau
-- Shared spatial math and procedural scatter utilities for Kraken Seas.
-- Adapted from fwjelaa/MapKit under open-source-first protocol (AGENTS.md Rule 9).

export type Zone = {
	center: Vector2?,
	radius: number?,
	min: Vector2?,
	max: Vector2?,
	a: Vector2?,
	b: Vector2?,
}

export type MapKit = {
	Scatter: {
		poisson: (min: Vector2, max: Vector2, r: number, rng: (Random | number)?, k: number?) -> { Vector2 },
		clusters: (
			min: Vector2,
			max: Vector2,
			spacing: number,
			radius: number,
			per: { number },
			minDist: number,
			rng: (Random | number)?
		) -> { Vector2 },
		excluded: (p: Vector2, zones: { Zone }?, clearance: number?) -> boolean,
	},
}

local Scatter = {}

local function toRng(rng: (Random | number)?): Random
	if typeof(rng) == "number" then
		return Random.new(rng)
	elseif rng ~= nil then
		return rng :: Random
	else
		return Random.new()
	end
end

-- Bridson's Poisson-disk sampling in the rectangle [min, max] (Vector2 X/Y).
function Scatter.poisson(
	min: Vector2,
	max: Vector2,
	r: number,
	rngInput: (Random | number)?,
	kInput: number?
): { Vector2 }
	local k = kInput or 30
	local rng = toRng(rngInput)
	local cell = r / math.sqrt(2)
	local gw = math.max(1, math.ceil((max.X - min.X) / cell))
	local gh = math.max(1, math.ceil((max.Y - min.Y) / cell))
	local grid: { [number]: Vector2 } = {}
	local points: { Vector2 } = {}
	local active: { Vector2 } = {}

	local function gi(p: Vector2): (number, number)
		return math.min(math.floor((p.X - min.X) / cell), gw - 1), math.min(math.floor((p.Y - min.Y) / cell), gh - 1)
	end

	local function fits(p: Vector2): boolean
		if p.X < min.X or p.X > max.X or p.Y < min.Y or p.Y > max.Y then
			return false
		end
		local cx, cy = gi(p)
		for x = math.max(cx - 2, 0), math.min(cx + 2, gw - 1) do
			for y = math.max(cy - 2, 0), math.min(cy + 2, gh - 1) do
				local q = grid[y * gw + x]
				if q and (q - p).Magnitude < r then
					return false
				end
			end
		end
		return true
	end

	local function add(p: Vector2)
		table.insert(points, p)
		table.insert(active, p)
		local cx, cy = gi(p)
		grid[cy * gw + cx] = p
	end

	add(Vector2.new(rng:NextNumber(min.X, max.X), rng:NextNumber(min.Y, max.Y)))
	while #active > 0 do
		local i = rng:NextInteger(1, #active)
		local base = active[i]
		local found = false
		for _ = 1, k do
			local a = rng:NextNumber(0, 2 * math.pi)
			local p = base + Vector2.new(math.cos(a), math.sin(a)) * rng:NextNumber(r, 2 * r)
			if fits(p) then
				add(p)
				found = true
				break
			end
		end
		if not found then
			active[i] = active[#active]
			table.remove(active)
		end
	end
	return points
end

-- Cluster centres at least `spacing` apart, each with per[1]..per[2] members within `radius`, members minDist apart.
function Scatter.clusters(
	min: Vector2,
	max: Vector2,
	spacing: number,
	radius: number,
	per: { number },
	minDist: number,
	rngInput: (Random | number)?
): { Vector2 }
	local rng = toRng(rngInput)
	local out: { Vector2 } = {}
	local centers = Scatter.poisson(min, max, spacing, rng)
	for _, c in centers do
		local n = rng:NextInteger(per[1], per[2])
		local members: { Vector2 } = {}
		local tries = 0
		while #members < n and tries < n * 30 do
			tries += 1
			local a = rng:NextNumber(0, 2 * math.pi)
			local p = c + Vector2.new(math.cos(a), math.sin(a)) * radius * math.sqrt(rng:NextNumber())
			local ok = true
			for _, q in members do
				if (q - p).Magnitude < minDist then
					ok = false
					break
				end
			end
			if ok then
				table.insert(members, p)
			end
		end
		for _, p in members do
			table.insert(out, p)
		end
	end
	return out
end

local function segmentDistance(p: Vector2, a: Vector2, b: Vector2): number
	local abX = b.X - a.X
	local abY = b.Y - a.Y
	local len2 = abX * abX + abY * abY
	local t = if len2 > 0 then math.clamp(((p.X - a.X) * abX + (p.Y - a.Y) * abY) / len2, 0, 1) else 0
	local closestX = a.X + abX * t
	local closestY = a.Y + abY * t
	local dx = p.X - closestX
	local dy = p.Y - closestY
	return math.sqrt(dx * dx + dy * dy)
end

-- clearance grows every zone (use the prop's radius so big props keep their edges out, not just their centre)
function Scatter.excluded(p: Vector2, zones: { Zone }?, clearance: number?): boolean
	local c = clearance or 0
	if not zones then
		return false
	end
	for _, z in zones do
		if z.center and z.radius and (p - z.center).Magnitude < z.radius + c then
			return true
		elseif
			z.min
			and z.max
			and p.X >= z.min.X - c
			and p.X <= z.max.X + c
			and p.Y >= z.min.Y - c
			and p.Y <= z.max.Y + c
		then
			return true
		elseif z.a and z.b and z.radius and segmentDistance(p, z.a, z.b) < z.radius + c then
			return true
		end
	end
	return false
end

local MapKit = table.freeze({
	Scatter = table.freeze(Scatter),
})

return MapKit
