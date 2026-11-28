--!strict
-- expect-error: Expected this to be 'number', but got 'string'
local Strata = require("../../../src")

-- selene: allow(unused_variable)
local Pet = Strata.struct({ name = Strata.string(), level = Strata.integer() })
type Pet = typeof(Pet.Type)

local pet: Pet = { name = "Rex", level = "two" }
return pet
