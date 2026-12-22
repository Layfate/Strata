--!strict
-- expect-error: "shield"
local Strata = require("../../../src")

-- selene: allow(unused_variable)
local Item = Strata.tagged({
	kind = {
		sword = Strata.struct({ damage = Strata.integer() }),
	},
})
type Item = typeof(Item.Type)

local item: Item = { kind = "shield", damage = 1 }
return item
