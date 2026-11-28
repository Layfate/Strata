--!strict
-- expect-error: Expected this to be 'number', but got 'string'
local Strata = require("../../../src")

local PlayerData = Strata.versioned({
	version = 1,
	schema = Strata.struct({
		pets = Strata.array(Strata.struct({ name = Strata.string() })),
	}),
})

local data = PlayerData:load(nil)
if data then
	local wrong: number = data.pets[1].name
	print(wrong)
end
return nil
