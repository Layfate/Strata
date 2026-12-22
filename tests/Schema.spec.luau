--!nonstrict
local Strata = require("../src")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	local function errorOf(schema, value)
		local ok, err = schema:check(value)
		expect(ok).toBe(false)
		return err
	end

	describe("number and integer", function()
		it("accepts numbers in range", function()
			local schema = Strata.number({ min = 0, max = 10 })
			expect((schema:check(5.5))).toBe(true)
			expect((schema:check(0))).toBe(true)
			expect((schema:check(10))).toBe(true)
		end)

		it("rejects the wrong type, out of range and non-finite values", function()
			local schema = Strata.number({ min = 0, max = 10 })
			expect(errorOf(schema, "5")).toBe('(root): expected number, got string "5"')
			expect(errorOf(schema, -1)).toBe("(root): must be at least 0, got -1")
			expect(errorOf(schema, 11)).toBe("(root): must be at most 10, got 11")
			expect(errorOf(schema, 0 / 0)).toContain("finite")
			expect(errorOf(schema, math.huge)).toContain("finite")
		end)

		it("integer rejects fractions and unsafe magnitudes", function()
			local schema = Strata.integer()
			expect(errorOf(schema, 1.5)).toBe("(root): expected an integer, got number 1.5")
			expect(errorOf(schema, 2 ^ 60)).toContain("2^53")
		end)

		it("defaults to 0, or the nearest bound", function()
			expect(Strata.integer():default()).toBe(0)
			expect(Strata.integer({ min = 1 }):default()).toBe(1)
			expect(Strata.integer({ min = 1.5 }):default()).toBe(2)
			expect(Strata.number({ max = -3 }):default()).toBe(-3)
			expect(Strata.integer({ default = 7 }):default()).toBe(7)
		end)

		it("rejects a default that breaks the schema when it's defined", function()
			expect(function()
				Strata.integer({ min = 1, default = 0 })
			end).toThrow("default value fails")
			expect(function()
				Strata.number({ min = 5, max = 1 })
			end).toThrow("greater than max")
		end)

		it("runs validate after the built-in checks", function()
			local even = Strata.integer({
				validate = function(value)
					return value % 2 == 0, "must be even"
				end,
			})
			expect((even:check(4))).toBe(true)
			expect(errorOf(even, 3)).toBe("(root): must be even")
		end)
	end)

	describe("string", function()
		it("checks length in characters, not bytes", function()
			local schema = Strata.string({ maxLength = 3 })
			expect((schema:check("añb"))).toBe(true)
			expect(errorOf(schema, "abcd")).toBe("(root): must be at most 3 characters, got 4")
		end)

		it("rejects invalid UTF-8", function()
			expect(errorOf(Strata.string(), "\255\254")).toBe("(root): expected valid UTF-8")
		end)

		it("checks the pattern", function()
			local schema = Strata.string({ pattern = "^%w+$", default = "a" })
			expect((schema:check("abc123"))).toBe(true)
			expect(errorOf(schema, "no spaces")).toContain("must match the pattern")
		end)

		it("needs an explicit default when '' doesn't fit", function()
			expect(function()
				Strata.string({ minLength = 1 })
			end).toThrow("pass a valid `default`")
		end)
	end)

	describe("boolean, literal, enum", function()
		it("boolean defaults to false", function()
			expect(Strata.boolean():default()).toBe(false)
			expect(Strata.boolean({ default = true }):default()).toBe(true)
			expect(errorOf(Strata.boolean(), 1)).toBe("(root): expected boolean, got number 1")
		end)

		it("literal accepts only its value", function()
			local schema = Strata.literal("v2")
			expect((schema:check("v2"))).toBe(true)
			expect(errorOf(schema, "v1")).toBe('(root): expected string "v2", got string "v1"')
		end)

		it("enum lists the allowed values and defaults to the first", function()
			local schema = Strata.enum({ "Bronze", "Silver", "Gold" })
			expect(schema:default()).toBe("Bronze")
			expect((schema:check("Gold"))).toBe(true)
			expect(errorOf(schema, "Platinum")).toBe(
				'(root): expected one of "Bronze", "Silver", "Gold", got string "Platinum"'
			)
		end)

		it("enum refuses duplicates and empty lists", function()
			expect(function()
				Strata.enum({})
			end).toThrow("non-empty")
			expect(function()
				Strata.enum({ "A", "A" })
			end).toThrow("listed twice")
		end)
	end)

	describe("optional and any", function()
		it("optional accepts nil and defaults to nil", function()
			local schema = Strata.optional(Strata.string())
			expect((schema:check(nil))).toBe(true)
			expect((schema:check("x"))).toBe(true)
			expect(schema:default()).toBeNil()
			expect(errorOf(schema, 3)).toBe("(root): expected string, got number 3")
		end)

		it("any accepts storable values only", function()
			local schema = Strata.any()
			expect((schema:check({ a = { 1, 2, 3 } }))).toBe(true)
			expect(errorOf(schema, function() end)).toContain("can't be stored")
		end)
	end)

	describe("array", function()
		it("checks every item and reports its index", function()
			local schema = Strata.array(Strata.integer())
			expect((schema:check({ 1, 2, 3 }))).toBe(true)
			expect(errorOf(schema, { 1, "two", 3 })).toBe('[2]: expected integer, got string "two"')
		end)

		it("rejects gaps and dictionaries", function()
			local schema = Strata.array(Strata.integer())
			expect(errorOf(schema, { [1] = 1, [3] = 3 })).toContain("no gaps")
			expect(errorOf(schema, { a = 1 })).toContain("no gaps")
		end)

		it("checks the item count", function()
			local schema = Strata.array(Strata.boolean(), { maxItems = 2 })
			expect(errorOf(schema, { true, true, true })).toBe("(root): must have at most 2 items, got 3")
		end)

		it("gives each call its own default table", function()
			local schema = Strata.array(Strata.integer(), { default = { 1, 2 } })
			local a, b = schema:default(), schema:default()
			expect(a).toEqual({ 1, 2 })
			expect(rawequal(a, b)).toBe(false)
		end)
	end)

	describe("map", function()
		it("checks keys and values", function()
			local schema = Strata.map(Strata.string({ maxLength = 5 }), Strata.integer())
			expect((schema:check({ sword = 1, bow = 2 }))).toBe(true)
			expect(errorOf(schema, { sword = 1.5 })).toBe("sword: expected an integer, got number 1.5")
			expect(errorOf(schema, { toolong = 1 })).toContain("bad key")
		end)

		it("quotes keys that aren't identifiers", function()
			local schema = Strata.map(Strata.string(), Strata.integer())
			expect(errorOf(schema, { ["Mr. Fluff"] = "x" })).toBe('["Mr. Fluff"]: expected integer, got string "x"')
		end)

		it("only allows string keys", function()
			expect(function()
				Strata.map(Strata.integer(), Strata.integer())
			end).toThrow("keys must be strings")
			local byRarity = Strata.map(Strata.enum({ "Common", "Rare" }), Strata.integer())
			expect((byRarity:check({ Rare = 2 }))).toBe(true)
		end)
	end)

	describe("struct", function()
		local Pet = Strata.struct({
			name = Strata.string({ maxLength = 20 }),
			level = Strata.integer({ min = 1, default = 1 }),
			nickname = Strata.optional(Strata.string()),
		})

		it("builds a default from its fields", function()
			expect(Pet:default()).toEqual({ name = "", level = 1 })
		end)

		it("reports the full path to a bad field", function()
			local Inventory = Strata.struct({ pets = Strata.array(Pet) })
			local err = errorOf(Inventory, { pets = { { name = "A", level = 1 }, { name = "B", level = 0 } } })
			expect(err).toBe("pets[2].level: must be at least 1, got 0")
		end)

		it("keeps storable extra fields by default", function()
			expect((Pet:check({ name = "A", level = 1, legacy = true }))).toBe(true)
			expect(errorOf(Pet, { name = "A", level = 1, legacy = function() end })).toContain("legacy")
			expect(errorOf(Pet, { name = "A", level = 1, [5] = true })).toContain("non-string key")
		end)

		it("rejects extra fields with extra = 'reject'", function()
			local Strict = Strata.struct({ a = Strata.integer() }, { extra = "reject" })
			expect(errorOf(Strict, { a = 1, b = 2 })).toBe("b: unknown field")
		end)

		it("strips extra fields in reconcile with extra = 'strip'", function()
			local Stripped = Strata.struct({ a = Strata.integer() }, { extra = "strip" })
			expect(Stripped:reconcile({ a = 1, b = 2 })).toEqual({ a = 1 })
		end)

		it("still refuses extra fields that can't be stored with extra = 'strip'", function()
			-- Data checked before a save hasn't been reconciled, so its extra
			-- fields would be saved.
			local Stripped = Strata.struct({ a = Strata.integer() }, { extra = "strip" })
			expect((Stripped:check({ a = 1, b = 2 }))).toBe(true)
			expect(errorOf(Stripped, { a = 1, b = function() end })).toBe("b: function can't be stored in a DataStore")
			expect(errorOf(Stripped, { a = 1, [5] = true })).toContain("non-string key")
		end)

		it("reconcile fills missing fields, also inside arrays and maps", function()
			local Data = Strata.struct({
				coins = Strata.integer(),
				pets = Strata.array(Pet),
				byId = Strata.map(Strata.string(), Pet),
			})
			local value = Data:reconcile({ pets = { { name = "A" } }, byId = { x = { name = "B" } } })
			expect(value).toEqual({
				coins = 0,
				pets = { { name = "A", level = 1 } },
				byId = { x = { name = "B", level = 1 } },
			})
		end)

		it("reconcile leaves wrong values for the check to report", function()
			local value = Pet:reconcile({ name = 5 })
			expect(value.name).toBe(5)
			expect(errorOf(Pet, value)).toBe("name: expected string, got number 5")
		end)

		it("refuses fields that aren't schemas", function()
			expect(function()
				Strata.struct({ a = 5 })
			end).toThrow("field 'a' is not a schema")
		end)
	end)

	describe("fallback", function()
		it("resets an invalid value to its default in reconcile", function()
			local Settings = Strata.struct({
				volume = Strata.fallback(Strata.number({ min = 0, max = 1, default = 0.5 })),
				music = Strata.boolean({ default = true }),
			})
			expect(Settings:reconcile({ volume = 7, music = false })).toEqual({ volume = 0.5, music = false })
			expect(Settings:reconcile({ volume = 0.2 })).toEqual({ volume = 0.2, music = true })
		end)
	end)

	describe("assert", function()
		it("returns the value or errors with the path", function()
			local schema = Strata.struct({ a = Strata.integer() })
			expect(schema:assert({ a = 1 }).a).toBe(1)
			expect(function()
				schema:assert({ a = "x" })
			end).toThrow('[Strata] a: expected integer, got string "x"')
		end)
	end)
	describe("checkAll", function()
		local Pet = Strata.struct({
			name = Strata.string({ maxLength = 5 }),
			level = Strata.integer({ min = 1, default = 1 }),
		})
		local Data = Strata.struct({
			coins = Strata.integer({ min = 0 }),
			pets = Strata.array(Pet, { maxItems = 2 }),
			byId = Strata.map(Strata.string({ maxLength = 3 }), Strata.integer()),
		}, { extra = "reject" })

		it("returns every error, in order", function()
			local errors = Data:checkAll({
				coins = -1,
				pets = { { name = "toolong", level = 0 }, { name = "ok", level = 1 }, { name = 3, level = 1 } },
				byId = { abcd = 1 },
				unknown = true,
			})
			expect(errors).toEqual({
				'byId: bad key string "abcd" ((root): must be at most 3 characters, got 4)',
				"coins: must be at least 0, got -1",
				"pets: must have at most 2 items, got 3",
				"pets[1].level: must be at least 1, got 0",
				"pets[1].name: must be at most 5 characters, got 7",
				"pets[3].name: expected string, got number 3",
				"unknown: unknown field",
			})
		end)

		it("is empty for valid data, and check still returns the first error", function()
			expect(#Data:checkAll(Data:default())).toBe(0)
			local ok, err = Data:check({ coins = -1, pets = { { name = 3 } }, byId = {} })
			expect(ok).toBe(false)
			expect(err).toBe("coins: must be at least 0, got -1")
		end)

		it("skips validate on a table that already has errors", function()
			local calls = 0
			local Checked = Strata.struct({ a = Strata.integer() }, {
				validate = function()
					calls += 1
					return true
				end,
			})
			calls = 0 -- defining the schema checked its default
			expect(Checked:checkAll({ a = "x" })).toEqual({ 'a: expected integer, got string "x"' })
			expect(calls).toBe(0)
		end)
	end)
end
