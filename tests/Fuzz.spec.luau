--!nonstrict
--[=[
	Property tests: thousands of random and corrupted values, run through
	every kind of schema and through `load`. Each property must hold for all
	of them:

	  - check and checkAll never throw, and agree with each other
	  - reconcile never throws
	  - a valid value survives encode then decode unchanged, and its encoded
	    form can be stored
	  - load never throws, never changes its input, and only returns data that
	    passes check and loads again unchanged
	  - Strata.size never underestimates real JSON (under Lune)

	The generator is seeded, so a failure always reproduces. A failure message
	names the seed and the value.
]=]
local Strata = require("../src")

local hasSerde, serde = pcall(require, "@lune/serde")

local SEEDS = { 1, 42, 1337, 2024, 99991 }
local RUNS_PER_SEED = 200

-- xorshift32: a small, deterministic generator. `random(n)` is 1..n.
local function generator(seed: number)
	local state = seed
	return function(n: number): number
		state = bit32.bxor(state, bit32.lshift(state, 13))
		state = bit32.bxor(state, bit32.rshift(state, 17))
		state = bit32.bxor(state, bit32.lshift(state, 5))
		return state % n + 1
	end
end

local CHARSET = { "a", "b", "z", "0", "9", " ", "_", '"', "\\", "/", "\n", "\t", "é", "日" }
local SPECIAL_NUMBERS = { 0 / 0, math.huge, -math.huge, 2 ^ 53 + 2, 2 ^ 60, -0, 1e300, 1e-300, 0.1, 1e20, 1.5e-7 }
local SPECIAL_STRINGS = { "", "\255", "\0", "\31", "\127", "a\nb", string.rep("x", 40), "\u{1F600}", "\xC3" }
local WORDS = { "sword", "potion", "shield", "Bronze", "Gold", "kind", "a", "b", "Rex" }
local KEYS = { "a", "b", "name", "level", "coins", "kind", "pets", "x", "y", "damage", "heals", "_version", "Cash" }

-- A random value of any kind, storable or not.
local function randomValue(random, depth: number): any
	local pick = random(15)
	if depth >= 3 and pick >= 11 then
		pick = random(10)
	end
	if pick == 1 then
		return nil
	elseif pick == 2 then
		return random(2) == 1
	elseif pick == 3 then
		return random(201) - 101
	elseif pick == 4 then
		return (random(2000001) - 1000001) / random(1000)
	elseif pick == 5 then
		return SPECIAL_NUMBERS[random(#SPECIAL_NUMBERS)]
	elseif pick == 6 then
		local parts = {}
		for index = 1, random(13) - 1 do
			parts[index] = CHARSET[random(#CHARSET)]
		end
		return table.concat(parts)
	elseif pick == 7 then
		return SPECIAL_STRINGS[random(#SPECIAL_STRINGS)]
	elseif pick == 8 then
		return WORDS[random(#WORDS)]
	elseif pick == 9 then
		return if random(2) == 1 then print else newproxy()
	elseif pick == 10 then
		return {}
	elseif pick == 11 then
		local list = {}
		for index = 1, random(6) - 1 do
			list[index] = randomValue(random, depth + 1) -- a nil leaves a gap
		end
		return list
	elseif pick == 12 or pick == 13 then
		local dict = {}
		for _ = 1, random(5) do
			dict[KEYS[random(#KEYS)]] = randomValue(random, depth + 1)
		end
		return dict
	elseif pick == 14 then
		-- selene: allow(mixed_table)
		return { randomValue(random, depth + 1), a = randomValue(random, depth + 1) }
	end
	local odd = random(3)
	if odd == 1 then
		return { [true] = 1 }
	elseif odd == 2 then
		return { [2.5] = "x" }
	end
	local loop = {}
	loop.self = loop
	return loop
end

-- `value` with random parts replaced, added or removed: data that is
-- almost right, the way a corrupted or outdated save is.
local function mutate(random, value: any, depth: number): any
	if type(value) == "table" and depth < 4 and random(3) ~= 1 then
		local copy = table.clone(value)
		local keys = {}
		for key in copy do
			table.insert(keys, key)
		end
		table.sort(keys, function(a, b)
			return tostring(a) < tostring(b)
		end)
		if #keys > 0 then
			local key = keys[random(#keys)]
			copy[key] = mutate(random, copy[key], depth + 1)
		end
		if random(6) == 1 then
			copy[KEYS[random(#KEYS)]] = randomValue(random, depth + 1)
		end
		if random(8) == 1 and #keys > 0 then
			copy[keys[random(#keys)]] = nil
		end
		return copy
	end
	if random(4) == 1 then
		return value
	end
	return randomValue(random, depth)
end

-- A deep copy that keeps metatables and survives cycles.
local function copyOf(value: any, seen: { [any]: any }?): any
	if type(value) ~= "table" then
		return value
	end
	local copies = seen or {}
	if copies[value] then
		return copies[value]
	end
	local copy = setmetatable({}, getmetatable(value))
	copies[value] = copy
	for key, child in value do
		copy[copyOf(key, copies)] = copyOf(child, copies)
	end
	return copy
end

-- Deep equality that treats NaN as equal to itself and survives cycles.
local function same(a: any, b: any, seen: { [any]: any }?): boolean
	if rawequal(a, b) or (a ~= a and b ~= b) then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	local visiting = seen or {}
	if visiting[a] == b then
		return true
	end
	visiting[a] = b
	for key, child in a do
		if not same(child, b[key], visiting) then
			return false
		end
	end
	for key in b do
		if a[key] == nil then
			return false
		end
	end
	return true
end

local function show(value: any, depth: number?): string
	local level = depth or 0
	if type(value) == "string" then
		return string.format("%q", value)
	elseif type(value) == "table" and level < 4 then
		local parts = {}
		for key, child in value do
			table.insert(parts, tostring(key) .. " = " .. show(child, level + 1))
		end
		table.sort(parts)
		return "{ " .. table.concat(parts, ", ") .. " }"
	end
	return tostring(value)
end

-- A codec for a made-up Point type, so codecs are fuzzed outside Roblox.
local Point = {}
Point.__index = Point
local function isPoint(value)
	return type(value) == "table" and getmetatable(value) == Point
end
local point = Strata.codec({
	name = "Point",
	stored = Strata.tuple({ Strata.number(), Strata.number() }),
	is = isPoint,
	encode = function(value)
		return { value.x, value.y }
	end,
	decode = function(stored)
		return setmetatable({ x = stored[1], y = stored[2] }, Point)
	end,
})

local Pet = Strata.struct({
	name = Strata.string({ maxLength = 10, default = "Pet" }),
	level = Strata.integer({ min = 1, max = 100, default = 1 }),
	nickname = Strata.optional(Strata.string()),
})

local Item = Strata.tagged({
	kind = {
		sword = Strata.struct({ damage = Strata.integer({ min = 1, default = 5 }) }),
		potion = Strata.struct({ heals = Strata.number({ min = 0 }) }, { extra = "reject" }),
	},
})

local SCHEMAS = {
	number = Strata.number({ min = -10, max = 10 }),
	integer = Strata.integer(),
	string = Strata.string({ pattern = "^%w*$" }),
	boolean = Strata.boolean(),
	literal = Strata.literal("sword"),
	enum = Strata.enum({ "Bronze", "Silver", "Gold" }),
	optional = Strata.optional(Strata.integer()),
	any = Strata.any(),
	array = Strata.array(Strata.integer(), { maxItems = 3 }),
	map = Strata.map(Strata.enum({ "a", "b" }), Strata.boolean(), { maxEntries = 1 }),
	tuple = Strata.tuple({ Strata.number(), Strata.string() }),
	point = point,
	pet = Pet,
	item = Item,
	fallback = Strata.fallback(Pet),
	strict = Strata.struct({ a = Strata.integer(), b = Strata.optional(point) }, { extra = "reject" }),
	stripped = Strata.struct({ a = Strata.boolean() }, { extra = "strip" }),
	throwing = Strata.struct({ n = Strata.integer() }, {
		validate = function(value)
			if value.n > 50 then
				error("validator blew up")
			end
			return value.n % 2 == 0, "must be even"
		end,
	}),
	everything = Strata.struct({
		coins = Strata.integer({ min = 0 }),
		pets = Strata.array(Pet, { maxItems = 4 }),
		items = Strata.map(Strata.string(), Item),
		home = point,
		path = Strata.array(point),
		spare = Strata.optional(point),
		pair = Strata.tuple({ point, Strata.integer() }),
	}),
}

local storable = Strata.any()

return function(t)
	local describe, it = t.describe, t.it

	local names = {}
	for name in SCHEMAS do
		table.insert(names, name)
	end
	table.sort(names)

	describe("every schema, with random and corrupted values", function()
		for _, name in names do
			local schema = SCHEMAS[name]
			it(name, function()
				for _, seed in SEEDS do
					local random = generator(seed)
					for run = 1, RUNS_PER_SEED do
						local value = if random(2) == 1
							then mutate(random, schema:default(), 0)
							else randomValue(random, 0)
						local function fail(message)
							error(("%s (seed %d, run %d, value %s)"):format(message, seed, run, show(value)), 0)
						end

						local checked, ok, err = pcall(schema.check, schema, value)
						if not checked then
							fail("check threw: " .. tostring(ok))
						end
						local collected, errors = pcall(schema.checkAll, schema, value)
						if not collected then
							fail("checkAll threw: " .. tostring(errors))
						end
						if ok ~= (#errors == 0) then
							fail(("check says %s but checkAll found %d errors"):format(tostring(ok), #errors))
						end
						if not ok and errors[1] ~= err then
							fail(
								("check's error %q isn't checkAll's first, %q"):format(
									tostring(err),
									tostring(errors[1])
								)
							)
						end

						local reconciled, result = pcall(schema.reconcile, schema, copyOf(value))
						if not reconciled then
							fail("reconcile threw: " .. tostring(result))
						end

						if ok then
							local encoded, stored = pcall(schema.encode, schema, value)
							if not encoded then
								fail("encode threw on a valid value: " .. tostring(stored))
							end
							local canStore, storeErr = storable:check(stored)
							if not canStore then
								fail("a valid value encoded to something that can't be stored: " .. tostring(storeErr))
							end
							-- The stored form must survive a round trip. (The value
							-- itself may not: a codec stores only what it encodes.)
							local decoded = schema:decode(stored)
							if not same(schema:encode(decoded), stored) then
								fail("decode then encode changed the stored form to " .. show(schema:encode(decoded)))
							end
							if schema:encode(decoded) == nil and stored ~= nil then
								fail("decode lost the value")
							end
							if not schema:check(decoded) then
								fail("the decoded value fails the check")
							end
							if hasSerde and stored ~= nil then
								local json = serde.encode("json", stored)
								if Strata.size(stored) < #json then
									fail(
										("size estimated %d bytes, but the JSON is %d"):format(
											Strata.size(stored),
											#json
										)
									)
								end
							end
						end
					end
				end
			end)
		end

		it("defaults always pass and are never shared", function()
			for _, name in names do
				local schema = SCHEMAS[name]
				local a, b = schema:default(), schema:default()
				if not schema:check(a) then
					error(name .. ": the default fails its own check")
				end
				if type(a) == "table" and not isPoint(a) and rawequal(a, b) then
					error(name .. ": two defaults are the same table")
				end
			end
		end)
	end)

	describe("load, with random and corrupted saves", function()
		local PlayerData = Strata.versioned({
			version = 3,
			unversionedAs = 0,
			schema = Strata.struct({
				coins = Strata.integer({ min = 0 }),
				pets = Strata.array(Pet, { maxItems = 4 }),
				equipped = Strata.fallback(Item),
				home = point,
			}),
			migrations = {
				[0] = function(data)
					data.coins = data.Cash
					data.Cash = nil
				end,
				[1] = function(data)
					data.pets = data.pets or {}
					return data
				end,
				[2] = function(data)
					if type(data.coins) == "number" and data.coins < 0 then
						data.coins = 0
					end
				end,
			},
		})
		local CODES = {
			NotATable = true,
			MissingVersion = true,
			BadVersion = true,
			NewerVersion = true,
			MigrationFailed = true,
			InvalidData = true,
		}
		local VERSIONS = { 0, 1, 2, 3, 4, -1, 1.5, "2", true }

		it("never throws, never changes its input, and returns only valid data", function()
			local loaded = 0
			for _, seed in SEEDS do
				local random = generator(seed)
				for run = 1, RUNS_PER_SEED * 2 do
					local raw
					local pick = random(4)
					if pick == 1 then
						raw = randomValue(random, 0)
					else
						raw = mutate(random, PlayerData:encode(PlayerData:new()), 0)
						if type(raw) == "table" and random(2) == 1 then
							raw._version = if random(4) == 1 then nil else VERSIONS[random(#VERSIONS)]
						end
					end
					local function fail(message)
						error(("%s (seed %d, run %d, raw %s)"):format(message, seed, run, show(raw)), 0)
					end

					local snapshot = copyOf(raw)
					local ran, data, err = pcall(PlayerData.load, PlayerData, raw)
					if not ran then
						fail("load threw: " .. tostring(data))
					end
					if not same(raw, snapshot) then
						fail("load changed its input")
					end
					if data == nil then
						if type(err) ~= "table" or not CODES[err.code] or type(err.message) ~= "string" then
							fail("load failed without a proper LoadError")
						end
						if err.code == "InvalidData" and (err.errors == nil or err.errors[1] ~= err.message) then
							fail("an InvalidData error doesn't list its message first")
						end
					else
						loaded += 1
						local valid, problem = PlayerData:check(data)
						if not valid then
							fail("load returned data that fails check: " .. tostring(problem))
						end
						local again = PlayerData:load(PlayerData:encode(data))
						if not same(again, data) then
							fail("loading the encoded data again changed it to " .. show(again))
						end
					end
				end
			end
			if loaded < 50 then
				error(("only %d random saves loaded; the generator isn't reaching valid data"):format(loaded))
			end
		end)
	end)
end
