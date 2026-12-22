--!nonstrict
local Strata = require("../src")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	local function errorOf(schema, value)
		local ok, err = schema:check(value)
		expect(ok).toBe(false)
		return err
	end

	local Item = Strata.tagged({
		kind = {
			sword = Strata.struct({ damage = Strata.integer({ min = 1, default = 5 }) }),
			potion = Strata.struct({
				heals = Strata.integer({ min = 0 }),
				uses = Strata.integer({ min = 1, default = 3 }),
			}),
		},
	})

	describe("tagged", function()
		it("accepts each variant, tag included", function()
			expect((Item:check({ kind = "sword", damage = 10 }))).toBe(true)
			expect((Item:check({ kind = "potion", heals = 20, uses = 1 }))).toBe(true)
		end)

		it("checks the fields of the variant the tag names", function()
			expect(errorOf(Item, { kind = "sword", damage = 0 })).toBe("damage: must be at least 1, got 0")
			expect(errorOf(Item, { kind = "potion", damage = 10 })).toBe("heals: expected integer, got nil")
		end)

		it("reports an unknown or missing tag at the tag's path", function()
			expect(errorOf(Item, { kind = "shield" })).toBe(
				'kind: expected one of "potion", "sword", got string "shield"'
			)
			expect(errorOf(Item, { damage = 1 })).toBe('kind: expected one of "potion", "sword", got nil')
			expect(errorOf(Item, 5)).toBe("(root): expected table, got number 5")
		end)

		it("reports paths inside arrays", function()
			local Inventory = Strata.array(Item)
			local err = errorOf(Inventory, { { kind = "sword", damage = 2 }, { kind = "potion", heals = -1 } })
			expect(err).toBe("[2].heals: must be at least 0, got -1")
		end)

		it("reconciles with the defaults of the variant the tag names", function()
			expect(Item:reconcile({ kind = "potion", heals = 4 })).toEqual({ kind = "potion", heals = 4, uses = 3 })
			expect(Item:reconcile({ kind = "sword" })).toEqual({ kind = "sword", damage = 5 })
		end)

		it("leaves an unknown tag for the check, and a fallback resets it", function()
			expect(Item:reconcile({ kind = "shield" })).toEqual({ kind = "shield" })
			local Equipped = Strata.fallback(Item)
			expect(Equipped:reconcile({ kind = "shield" })).toEqual({ kind = "potion", heals = 0, uses = 3 })
		end)

		it("defaults to the first variant by name, or the one named by `default`", function()
			expect(Item:default()).toEqual({ kind = "potion", heals = 0, uses = 3 })
			local Swords = Strata.tagged({
				kind = {
					sword = Strata.struct({ damage = Strata.integer({ min = 1 }) }),
					potion = Strata.struct({}),
				},
			}, { default = "sword" })
			expect(Swords:default()).toEqual({ kind = "sword", damage = 1 })
		end)

		it("keeps each variant's options: extra fields and validate", function()
			local Strict = Strata.tagged({
				type = {
					a = Strata.struct({ x = Strata.integer() }, { extra = "reject" }),
					b = Strata.struct({ y = Strata.integer() }, {
						extra = "strip",
						validate = function(value)
							return value.y ~= 13, "unlucky"
						end,
					}),
				},
			})
			expect((Strict:check({ type = "a", x = 1 }))).toBe(true)
			expect(errorOf(Strict, { type = "a", x = 1, z = 2 })).toBe("z: unknown field")
			expect(Strict:reconcile({ type = "b", y = 1, z = 2 })).toEqual({ type = "b", y = 1 })
			expect(errorOf(Strict, { type = "b", y = 13 })).toBe("(root): unlucky")
		end)

		it("refuses bad definitions", function()
			expect(function()
				Strata.tagged({ kind = { sword = Strata.struct({ kind = Strata.string() }) } })
			end).toThrow("declares the tag field 'kind'")
			expect(function()
				Strata.tagged({ kind = { sword = Strata.integer() } })
			end).toThrow("variant 'sword' must be a Strata.struct")
			expect(function()
				Strata.tagged({ kind = {} })
			end).toThrow("at least one variant")
			expect(function()
				Strata.tagged({ kind = { a = Strata.struct({}) }, other = {} })
			end).toThrow("pass the tag field and its variants")
			expect(function()
				Strata.tagged({ kind = { a = Strata.struct({}) } }, { default = "b" })
			end).toThrow("the default 'b' isn't one of the variants")
		end)
	end)
end
