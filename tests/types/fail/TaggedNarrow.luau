--!strict
-- expect-error: Key 'damage' not found
local Strata = require("../../../src")

-- selene: allow(unused_variable)
local Item = Strata.tagged({
	kind = {
		sword = Strata.struct({ damage = Strata.integer() }),
		potion = Strata.struct({ heals = Strata.integer() }),
	},
})
type Item = typeof(Item.Type)

local function heal(item: Item): number
	if item.kind == "potion" then
		return item.damage
	end
	return 0
end
return heal
