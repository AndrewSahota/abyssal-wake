--!strict
-- WorldConfig spec (src/shared/WorldConfig/init.luau).

return function()
	local WorldConfig = TestShared.WorldConfig
	local Vector3 = TestShared.Vector3

	describe("WorldConfig", function()
		it("is deep-frozen", function()
			expect(table.isfrozen(WorldConfig)).to.equal(true)
			expect(table.isfrozen(WorldConfig.BOUNDS)).to.equal(true)
			expect(table.isfrozen(WorldConfig.ISLAND_SHORELINES)).to.equal(true)
			expect(table.isfrozen(WorldConfig.PLUNDER_BOB)).to.equal(true)
		end)

		it("defines all 8 canonical island shorelines with valid bounds", function()
			expect(#WorldConfig.ISLAND_SHORELINES).to.equal(8)
			for _, shore in WorldConfig.ISLAND_SHORELINES do
				expect(shore.halfX > 0).to.equal(true)
				expect(shore.halfZ > 0).to.equal(true)
				expect(shore.minZ < shore.maxZ).to.equal(true)
			end
		end)

		it("checks hull and cannon bounds accurately", function()
			expect(WorldConfig.isInBounds(Vector3.new(-400, 0.5, 1520))).to.equal(true)
			expect(WorldConfig.isInBounds(Vector3.new(14001, 0, 0))).to.equal(false)
			expect(WorldConfig.isInBounds(Vector3.new(0, 50, 0))).to.equal(true)
			expect(WorldConfig.isInCannonBounds(Vector3.new(0, 20, 0))).to.equal(true)
			expect(WorldConfig.isInCannonBounds(Vector3.new(0, 21, 0))).to.equal(false)
		end)

		it("computes shore distance and mooring pin eligibility", function()
			expect(WorldConfig.isWithinShoreDistance(Vector3.new(-400, 0.5, 1520), 30)).to.equal(true)
			expect(WorldConfig.isWithinShoreDistance(Vector3.new(0, 0.25, -5000), 30)).to.equal(false)
			local harbor = WorldConfig.ISLAND_SHORELINES[1]
			expect(WorldConfig.distanceToShore(Vector3.new(-400, 0, 1520), harbor)).to.equal(27)
		end)

		it("exposes shared attribute and loot constants", function()
			expect(WorldConfig.WATER_Y).to.equal(0)
			expect(WorldConfig.KRAKEN_PINNED_ATTRIBUTE).to.equal("KrakenPinned")
			expect(WorldConfig.CREW_BANNER_ATTRIBUTE).to.equal("CrewBanner")
			expect(WorldConfig.STORM_INTENSITY_ATTRIBUTE).to.equal("StormIntensity")
			expect(WorldConfig.PLUNDER_BOB.yMin < WorldConfig.PLUNDER_BOB.yMax).to.equal(true)
		end)
	end)
end
