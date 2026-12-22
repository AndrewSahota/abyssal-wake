--!strict
-- MathUtil spec (src/shared/MathUtil.luau).
-- Pure-Luau module: required directly by Lune (no Roblox globals beyond the
-- math library, so no stubs are needed).
--
-- Work packet WP-01-PILOT (claim C-24, 2026-11-16): behavior contract for the
-- six pure helpers. Float-sensitive expectations use only exactly
-- representable values (integers, halves) or TestEZ's be.close with a 1e-9
-- margin -- never bare equality on irrational multiples like 1.5 * math.pi.

local MathUtil = require("../shared/MathUtil")

return function()
	describe("clamp", function()
		it("returns the value unchanged inside the range, bounds included", function()
			expect(MathUtil.clamp(5, 0, 10)).to.equal(5)
			expect(MathUtil.clamp(0, 0, 10)).to.equal(0)
			expect(MathUtil.clamp(10, 0, 10)).to.equal(10)
		end)

		it("clamps below the range to min and above the range to max", function()
			expect(MathUtil.clamp(-3, 0, 10)).to.equal(0)
			expect(MathUtil.clamp(42, 0, 10)).to.equal(10)
		end)

		it("with equal bounds (min == max), returns that bound for every value", function()
			expect(MathUtil.clamp(7, 7, 7)).to.equal(7)
			expect(MathUtil.clamp(-100, 7, 7)).to.equal(7)
			expect(MathUtil.clamp(100, 7, 7)).to.equal(7)
		end)

		it("errors when min > max", function()
			expect(pcall(MathUtil.clamp, 5, 10, 0)).to.equal(false)
		end)

		it("handles an all-negative range", function()
			expect(MathUtil.clamp(-5, -10, -1)).to.equal(-5)
			expect(MathUtil.clamp(-11, -10, -1)).to.equal(-10)
			expect(MathUtil.clamp(-0.5, -10, -1)).to.equal(-1)
		end)
	end)

	describe("lerp", function()
		it("returns a at t = 0 and b at t = 1", function()
			expect(MathUtil.lerp(10, 20, 0)).to.equal(10)
			expect(MathUtil.lerp(10, 20, 1)).to.equal(20)
		end)

		it("returns the midpoint at t = 0.5", function()
			expect(MathUtil.lerp(10, 20, 0.5)).to.equal(15)
		end)

		it("extrapolates for t outside [0, 1]", function()
			expect(MathUtil.lerp(10, 20, 2)).to.equal(30)
			expect(MathUtil.lerp(10, 20, -1)).to.equal(0)
		end)

		it("with equal endpoints returns that endpoint for any t", function()
			expect(MathUtil.lerp(4, 4, 0.3)).to.equal(4)
			expect(MathUtil.lerp(4, 4, 17)).to.equal(4)
		end)
	end)

	describe("roundTo", function()
		it("rounds to an integer when decimals <= 0", function()
			expect(MathUtil.roundTo(3.7, 0)).to.equal(4)
			expect(MathUtil.roundTo(-3.7, 0)).to.equal(-4)
			expect(MathUtil.roundTo(2.4, -1)).to.equal(2)
		end)

		it("rounds to 2 decimal places", function()
			expect(MathUtil.roundTo(3.14159, 2)).to.equal(3.14)
		end)

		it("rounds to 4 decimal places", function()
			expect(MathUtil.roundTo(3.14159, 4)).to.equal(3.1416)
		end)

		it("rounds negative numbers to the nearest scaled digit", function()
			expect(MathUtil.roundTo(-2.71828, 2)).to.equal(-2.72)
		end)

		it("rounds halves away from zero (math.round semantics)", function()
			expect(MathUtil.roundTo(2.5, 0)).to.equal(3)
			expect(MathUtil.roundTo(-2.5, 0)).to.equal(-3)
		end)

		it("rounds to 1 decimal place", function()
			expect(MathUtil.roundTo(3.14159, 1)).to.equal(3.1)
		end)

		it("keeps a value already exact at the target scale unchanged", function()
			expect(MathUtil.roundTo(0.25, 2)).to.equal(0.25)
		end)
	end)

	describe("deadzone", function()
		it("returns 0 inside the deadzone, positive or negative", function()
			expect(MathUtil.deadzone(0.05, 0.1)).to.equal(0)
			expect(MathUtil.deadzone(-0.05, 0.1)).to.equal(0)
		end)

		it("returns the value unchanged outside the deadzone", function()
			expect(MathUtil.deadzone(0.25, 0.1)).to.equal(0.25)
			expect(MathUtil.deadzone(-0.25, 0.1)).to.equal(-0.25)
		end)

		it("with a zero threshold, only exact zero collapses", function()
			expect(MathUtil.deadzone(5, 0)).to.equal(5)
			expect(MathUtil.deadzone(0, 0)).to.equal(0)
		end)

		it("collapses a value exactly ON the threshold (|value| <= threshold)", function()
			expect(MathUtil.deadzone(0.1, 0.1)).to.equal(0)
			expect(MathUtil.deadzone(-0.1, 0.1)).to.equal(0)
		end)

		it("errors on a negative threshold", function()
			expect(pcall(MathUtil.deadzone, 1, -0.1)).to.equal(false)
		end)
	end)

	describe("angleDifference", function()
		it("returns 0 for equal angles", function()
			expect(MathUtil.angleDifference(0.75, 0.75)).to.equal(0)
		end)

		it("returns the positive acute difference", function()
			expect(MathUtil.angleDifference(2, 1)).to.equal(1)
		end)

		it("returns the negative difference for a reversed pair", function()
			expect(MathUtil.angleDifference(1, 3)).to.equal(-2)
		end)

		it("maps the packet example (0 vs 1.5*pi) to +0.5*pi", function()
			expect(MathUtil.angleDifference(0, math.pi * 1.5)).to.be.near(math.pi * 0.5, 1e-9)
		end)

		it("lands exactly on +pi (never -pi) for the half-turn boundary, both directions", function()
			expect(MathUtil.angleDifference(0, math.pi)).to.equal(math.pi)
			expect(MathUtil.angleDifference(math.pi, 0)).to.equal(math.pi)
		end)

		it("wraps |a - b| > pi into the shortest arc", function()
			expect(MathUtil.angleDifference(0, 4)).to.equal(-4 + 2 * math.pi)
			expect(MathUtil.angleDifference(3, 1)).to.equal(2)
		end)

		it("maps a full-turn difference to 0", function()
			expect(MathUtil.angleDifference(0.75, 0.75 + 2 * math.pi)).to.equal(0)
			expect(MathUtil.angleDifference(0.75 + 2 * math.pi, 0.75)).to.equal(0)
		end)

		it("reads the +-pi half-turn pair as equivalent (difference 0)", function()
			expect(MathUtil.angleDifference(math.pi, -math.pi)).to.equal(0)
			expect(MathUtil.angleDifference(-math.pi, math.pi)).to.equal(0)
		end)

		it("keeps a negative difference that spans zero inside the contract range", function()
			expect(MathUtil.angleDifference(-0.5, 0.5)).to.be.near(-1, 1e-9)
		end)
	end)

	describe("mapRange", function()
		it("maps the input midpoint to the output midpoint, either output direction", function()
			expect(MathUtil.mapRange(5, 0, 10, 0, 100)).to.equal(50)
			expect(MathUtil.mapRange(5, 0, 10, 100, 0)).to.equal(50)
		end)

		it("extrapolates outside the input range (unclamped)", function()
			expect(MathUtil.mapRange(15, 0, 10, 0, 100)).to.equal(150)
		end)

		it("returns outMin when the input range is degenerate (inMin == inMax)", function()
			expect(MathUtil.mapRange(5, 3, 3, 7, 9)).to.equal(7)
		end)

		it("maps through a reversed input range (inMin > inMax)", function()
			expect(MathUtil.mapRange(5, 10, 0, 0, 100)).to.equal(50)
		end)

		it("returns outMin for a degenerate input range even when the output range is reversed", function()
			expect(MathUtil.mapRange(5, 3, 3, 9, 7)).to.equal(9)
		end)
	end)

	describe("module contract", function()
		it("exposes exactly the six packet functions", function()
			expect(type(MathUtil.clamp)).to.equal("function")
			expect(type(MathUtil.lerp)).to.equal("function")
			expect(type(MathUtil.roundTo)).to.equal("function")
			expect(type(MathUtil.deadzone)).to.equal("function")
			expect(type(MathUtil.angleDifference)).to.equal("function")
			expect(type(MathUtil.mapRange)).to.equal("function")
		end)

		it("is frozen -- writes to the module error", function()
			expect(pcall(function()
				MathUtil.newField = true
			end)).to.equal(false)
		end)
	end)
end
