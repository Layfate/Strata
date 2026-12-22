--!nonstrict
-- Runs the test suite: `lune run tests/run` or `luau tests/run.luau`.

local TestKit = require("./TestKit")

local failed = TestKit.run({
	{ name = "Schema", spec = require("./Schema.spec") },
	{ name = "Storable", spec = require("./Storable.spec") },
	{ name = "Versioned", spec = require("./Versioned.spec") },
	{ name = "Tagged", spec = require("./Tagged.spec") },
	{ name = "Codec", spec = require("./Codec.spec") },
	{ name = "Size", spec = require("./Size.spec") },
	{ name = "Roblox", spec = require("./Roblox.spec") },
	{ name = "Fuzz", spec = require("./Fuzz.spec") },
})

if failed > 0 then
	error(("%d test(s) failed"):format(failed), 0)
end
