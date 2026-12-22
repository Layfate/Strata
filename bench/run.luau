--!nonstrict
-- Times Strata on a large, realistic save: `lune run bench/run` or
-- `luau bench/run.luau`. Numbers depend on the machine; compare runs on the
-- same one.
local Strata = require("../src")

local Pet = Strata.struct({
	name = Strata.string({ maxLength = 20, default = "Pet" }),
	level = Strata.integer({ min = 1, max = 100, default = 1 }),
	xp = Strata.number({ min = 0 }),
	rarity = Strata.enum({ "Common", "Rare", "Epic", "Legendary" }),
})

local Item = Strata.tagged({
	kind = {
		sword = Strata.struct({
			damage = Strata.integer({ min = 1, default = 5 }),
			enchant = Strata.optional(Strata.string()),
		}),
		potion = Strata.struct({ heals = Strata.integer({ min = 0 }), uses = Strata.integer({ min = 1, default = 3 }) }),
	},
})

local PlayerData = Strata.versioned({
	version = 2,
	schema = Strata.struct({
		coins = Strata.integer({ min = 0 }),
		pets = Strata.array(Pet, { maxItems = 500 }),
		items = Strata.map(Strata.string(), Item),
		quests = Strata.map(Strata.string(), Strata.boolean()),
		settings = Strata.struct({
			music = Strata.fallback(Strata.boolean({ default = true })),
			volume = Strata.fallback(Strata.number({ min = 0, max = 1, default = 0.5 })),
		}),
	}),
	migrations = {
		[1] = function(data)
			data.coins = data.Cash
			data.Cash = nil
		end,
	},
})

-- A big save: 200 pets, 300 items, 500 quests.
local raw = { _version = 1, Cash = 123456, pets = {}, items = {}, quests = {}, settings = {} }
for index = 1, 200 do
	raw.pets[index] = { name = "Pet" .. index, level = index % 100 + 1, xp = index * 13.5, rarity = "Rare" }
end
for index = 1, 300 do
	raw.items["item" .. index] = if index % 2 == 0
		then { kind = "sword", damage = index }
		else { kind = "potion", heals = index, uses = 2 }
end
for index = 1, 500 do
	raw.quests["quest" .. index] = index % 3 == 0
end

local data = assert(PlayerData:load(raw))
local bytes = PlayerData:size(data)

local function bench(name: string, fn: () -> ())
	for _ = 1, 20 do
		fn()
	end
	local runs, start = 0, os.clock()
	repeat
		fn()
		runs += 1
	until os.clock() - start > 0.5
	local each = (os.clock() - start) / runs
	print(("%-34s %8.3f ms"):format(name, each * 1000))
end

print(("A save of 200 pets, 300 items and 500 quests: about %d bytes"):format(bytes))
bench("load (migrate, reconcile, check)", function()
	PlayerData:load(raw)
end)
bench("check (before a save)", function()
	PlayerData:check(data)
end)
bench("checkAll", function()
	PlayerData:checkAll(data)
end)
bench("encode", function()
	PlayerData:encode(data)
end)
bench("size", function()
	Strata.size(data)
end)
