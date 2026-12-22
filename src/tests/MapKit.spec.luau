--!strict
-- MapKit.spec.luau
-- TestEZ specification validating MapKit spatial and scatter functions:
-- MapKit.Scatter.poisson, MapKit.Scatter.clusters, MapKit.Scatter.excluded.

return function()
	local MapKit = (TestShared :: any).MapKit
	local Vector2 = (TestShared :: any).Roblox.Vector2

	describe("MapKit module shape", function()
		it("exposes Scatter subtable with poisson, clusters, and excluded", function()
			expect(MapKit).to.be.ok()
			expect(MapKit.Scatter).to.be.ok()
			expect(type(MapKit.Scatter.poisson)).to.equal("function")
			expect(type(MapKit.Scatter.clusters)).to.equal("function")
			expect(type(MapKit.Scatter.excluded)).to.equal("function")
		end)

		it("is frozen — the facade and Scatter error on writes (layout data integrity)", function()
			expect(pcall(function()
				(MapKit :: any).newField = true
			end)).to.equal(false)
			expect(pcall(function()
				(MapKit.Scatter :: any).newField = true
			end)).to.equal(false)
		end)
	end)

	describe("MapKit.Scatter.poisson", function()
		it("keeps minimum distance between any pair of points", function()
			local min = Vector2.new(0, 0)
			local max = Vector2.new(100, 100)
			local r = 8
			local pts = MapKit.Scatter.poisson(min, max, r, 4)
			expect(#pts > 50).to.equal(true)
			for i = 1, #pts do
				for j = i + 1, #pts do
					expect((pts[i] - pts[j]).Magnitude >= r - 1e-5).to.equal(true)
				end
			end
		end)

		it("is deterministic per seed", function()
			local min = Vector2.new(0, 0)
			local max = Vector2.new(50, 50)
			local a = MapKit.Scatter.poisson(min, max, 5, 7)
			local b = MapKit.Scatter.poisson(min, max, 5, 7)
			expect(#a).to.equal(#b)
			expect((a[#a] - b[#b]).Magnitude < 1e-9).to.equal(true)
		end)

		it("stays within the bounding box", function()
			local min = Vector2.new(10, 20)
			local max = Vector2.new(80, 90)
			local pts = MapKit.Scatter.poisson(min, max, 6, 42)
			for _, p in pts do
				expect(p.X >= min.X and p.X <= max.X).to.equal(true)
				expect(p.Y >= min.Y and p.Y <= max.Y).to.equal(true)
			end
		end)

		it("still returns an in-box point when the box is smaller than one grid cell", function()
			local min = Vector2.new(0, 0)
			local max = Vector2.new(1, 1)
			local pts = MapKit.Scatter.poisson(min, max, 8, 99)
			expect(#pts >= 1).to.equal(true)
			for _, p in pts do
				expect(p.X >= min.X and p.X <= max.X and p.Y >= min.Y and p.Y <= max.Y).to.equal(true)
			end
		end)

		it("keeps every point at least r from the first seed point too (single-point box)", function()
			-- A 2×2 box with r = 1.5: the seed lands anywhere in it and no other
			-- point can fit, so the sample is exactly the seed — its own distance
			-- rule degenerates, but the pairwise rule must still hold over the
			-- returned set.
			local pts = MapKit.Scatter.poisson(Vector2.new(0, 0), Vector2.new(2, 2), 1.5, 555)
			expect(#pts >= 1).to.equal(true)
			for i = 1, #pts do
				for j = i + 1, #pts do
					expect((pts[i] - pts[j]).Magnitude >= 1.5 - 1e-5).to.equal(true)
				end
			end
		end)
	end)

	describe("MapKit.Scatter.excluded", function()
		it("correctly checks circle, rectangle, and capsule zones", function()
			local zones = {
				{ center = Vector2.new(0, 0), radius = 5 },
				{ min = Vector2.new(20, 20), max = Vector2.new(30, 30) },
				{ a = Vector2.new(-50, 40), b = Vector2.new(50, 40), radius = 3 },
			}
			expect(MapKit.Scatter.excluded(Vector2.new(3, 3), zones)).to.equal(true)
			expect(MapKit.Scatter.excluded(Vector2.new(25, 22), zones)).to.equal(true)
			expect(MapKit.Scatter.excluded(Vector2.new(10, 42), zones)).to.equal(true)
			expect(MapKit.Scatter.excluded(Vector2.new(10, 10), zones)).to.equal(false)
		end)

		it("respects clearance inflation parameter", function()
			local zones = {
				{ center = Vector2.new(0, 0), radius = 5 },
			}
			local p = Vector2.new(0, 7)
			expect(MapKit.Scatter.excluded(p, zones, 0)).to.equal(false)
			expect(MapKit.Scatter.excluded(p, zones, 3)).to.equal(true)
		end)

		it("returns false for a nil zone list and for an empty zone list", function()
			local p = Vector2.new(0, 0)
			expect(MapKit.Scatter.excluded(p, nil)).to.equal(false)
			expect(MapKit.Scatter.excluded(p, {})).to.equal(false)
		end)

		it("ignores a malformed zone (center without radius) instead of erroring", function()
			local zones = {
				{ center = Vector2.new(0, 0) },
			}
			expect(MapKit.Scatter.excluded(Vector2.new(0, 0), zones)).to.equal(false)
		end)

		it("excludes points exactly on a rectangle edge (inclusive bounds)", function()
			local zones = {
				{ min = Vector2.new(20, 20), max = Vector2.new(30, 30) },
			}
			expect(MapKit.Scatter.excluded(Vector2.new(20, 25), zones)).to.equal(true)
			expect(MapKit.Scatter.excluded(Vector2.new(25, 20), zones)).to.equal(true)
			expect(MapKit.Scatter.excluded(Vector2.new(30, 30), zones)).to.equal(true)
			expect(MapKit.Scatter.excluded(Vector2.new(19.999, 25), zones)).to.equal(false)
			expect(MapKit.Scatter.excluded(Vector2.new(25, 30.001), zones)).to.equal(false)
		end)

		it("clearance inflates rectangles too", function()
			local zones = {
				{ min = Vector2.new(20, 20), max = Vector2.new(30, 30) },
			}
			local p = Vector2.new(19, 25)
			expect(MapKit.Scatter.excluded(p, zones, 0)).to.equal(false)
			expect(MapKit.Scatter.excluded(p, zones, 2)).to.equal(true)
		end)

		it("clearance inflates capsule zones too", function()
			local zones = {
				{ a = Vector2.new(-50, 40), b = Vector2.new(50, 40), radius = 3 },
			}
			local p = Vector2.new(10, 44) -- 4 studs off the segment axis
			expect(MapKit.Scatter.excluded(p, zones, 0)).to.equal(false)
			expect(MapKit.Scatter.excluded(p, zones, 1.5)).to.equal(true)
		end)

		it("capsule boundary is strict: a point exactly at radius distance is NOT excluded", function()
			local zones = {
				{ a = Vector2.new(-50, 40), b = Vector2.new(50, 40), radius = 3 },
			}
			expect(MapKit.Scatter.excluded(Vector2.new(10, 43), zones)).to.equal(false)
			expect(MapKit.Scatter.excluded(Vector2.new(10, 42.5), zones)).to.equal(true)
		end)
	end)

	describe("MapKit.Scatter.clusters", function()
		it("generates clustered points within radius", function()
			local min = Vector2.new(0, 0)
			local max = Vector2.new(100, 100)
			local pts = MapKit.Scatter.clusters(min, max, 30, 10, { 3, 5 }, 2, 123)
			expect(#pts > 0).to.equal(true)
		end)

		it("is deterministic per seed", function()
			local min = Vector2.new(0, 0)
			local max = Vector2.new(100, 100)
			local a = MapKit.Scatter.clusters(min, max, 30, 10, { 3, 5 }, 2, 321)
			local b = MapKit.Scatter.clusters(min, max, 30, 10, { 3, 5 }, 2, 321)
			expect(#a).to.equal(#b)
			for i = 1, #a do
				expect((a[i] - b[i]).Magnitude < 1e-9).to.equal(true)
			end
		end)

		it("keeps every member within `radius` of a cluster centre (layout data integrity)", function()
			local min = Vector2.new(0, 0)
			local max = Vector2.new(100, 100)
			local spacing = 30
			local radius = 10
			local pts = MapKit.Scatter.clusters(min, max, spacing, radius, { 3, 5 }, 2, 77)
			-- The centres are the first phase of the same seeded rng stream, so
			-- re-running poisson with the same seed replicates them exactly.
			local centers = MapKit.Scatter.poisson(min, max, spacing, 77)
			expect(#centers >= 1).to.equal(true)
			for _, p in pts do
				local nearest = math.huge
				for _, c in centers do
					nearest = math.min(nearest, (p - c).Magnitude)
				end
				expect(nearest <= radius + 1e-6).to.equal(true)
			end
		end)

		it("never emits more than per[2] members per cluster centre", function()
			local min = Vector2.new(0, 0)
			local max = Vector2.new(100, 100)
			local spacing = 30
			local per = { 3, 5 }
			local pts = MapKit.Scatter.clusters(min, max, spacing, 10, per, 2, 4242)
			local centers = MapKit.Scatter.poisson(min, max, spacing, 4242)
			expect(#pts <= #centers * per[2]).to.equal(true)
		end)
	end)
end
