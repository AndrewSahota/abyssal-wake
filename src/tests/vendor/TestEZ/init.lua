-- TestEZ, vendored from https://github.com/roblox/testez (Apache-2.0, see LICENSE).
local Expectation = require("./Expectation")
local TestBootstrap = require("./TestBootstrap")
local TestEnum = require("./TestEnum")
local TestPlan = require("./TestPlan")
local TestPlanner = require("./TestPlanner")
local TestResults = require("./TestResults")
local TestRunner = require("./TestRunner")
local TestSession = require("./TestSession")
local TextReporter = require("./Reporters/TextReporter")
local TextReporterQuiet = require("./Reporters/TextReporterQuiet")
local TeamCityReporter = require("./Reporters/TeamCityReporter")

local function run(testRoot, callback)
	local modules = TestBootstrap:getModules(testRoot)
	local plan = TestPlanner.createPlan(modules)
	local results = TestRunner.runPlan(plan)

	callback(results)
end

local TestEZ = {
	run = run,

	Expectation = Expectation,
	TestBootstrap = TestBootstrap,
	TestEnum = TestEnum,
	TestPlan = TestPlan,
	TestPlanner = TestPlanner,
	TestResults = TestResults,
	TestRunner = TestRunner,
	TestSession = TestSession,

	Reporters = {
		TextReporter = TextReporter,
		TextReporterQuiet = TextReporterQuiet,
		TeamCityReporter = TeamCityReporter,
	},
}

return TestEZ
