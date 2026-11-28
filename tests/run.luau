--!nonstrict
-- Runs the test suite: `lune run tests/run` or `luau tests/run.luau`.

local TestKit = require("./TestKit")

local failed = TestKit.run({
	{ name = "Schema", spec = require("./Schema.spec") },
	{ name = "Storable", spec = require("./Storable.spec") },
	{ name = "Versioned", spec = require("./Versioned.spec") },
})

if failed > 0 then
	error(("%d test(s) failed"):format(failed), 0)
end
