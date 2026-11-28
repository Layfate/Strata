--!strict
-- Must type check with no errors: the struct type is inferred from the schema.
local Strata = require("../../../src")

local PlayerData = Strata.versioned({
	version = 1,
	schema = Strata.struct({
		coins = Strata.integer({ min = 0 }),
		title = Strata.optional(Strata.string()),
		rank = Strata.enum({ "Bronze", "Silver" }),
		pets = Strata.array(Strata.struct({
			name = Strata.string(),
			level = Strata.integer(),
		})),
		counts = Strata.map(Strata.string(), Strata.integer()),
	}),
})

type PlayerData = typeof(PlayerData.Type)

local data: PlayerData = {
	coins = 10,
	rank = "Bronze",
	pets = { { name = "Rex", level = 2 } },
	counts = { sword = 1 },
}

local loaded = PlayerData:load(nil)
if loaded then
	local coins: number = loaded.coins
	local title: string? = loaded.title
	local petName: string = loaded.pets[1].name
	print(coins, title, petName, data)
end

return nil
