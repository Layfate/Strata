--!nonstrict
-- DataStore storability rules, through Strata.any().
local Strata = require("../src")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect
	local any = Strata.any()

	local function errorOf(value)
		local ok, err = any:check(value)
		expect(ok).toBe(false)
		return err
	end

	describe("storable values", function()
		it("accepts JSON-shaped data", function()
			expect((any:check(nil))).toBe(true)
			expect((any:check({}))).toBe(true)
			expect((any:check({ a = { 1, 2, { b = "c" } }, d = true }))).toBe(true)
		end)

		it("rejects mixed tables and sparse arrays", function()
			-- selene: allow(mixed_table)
			expect(errorOf({ 1, 2, x = 3 })).toContain("only string keys")
			expect(errorOf({ [1] = "a", [5] = "b" })).toContain("only string keys")
		end)

		it("rejects NaN and infinity, even when nested", function()
			expect(errorOf({ stats = { speed = 0 / 0 } })).toBe(
				"stats.speed: numbers must be finite to be stored, got nan"
			)
		end)

		it("rejects invalid UTF-8 strings", function()
			expect(errorOf({ name = "\255" })).toContain("UTF-8")
		end)

		it("rejects keys that aren't valid UTF-8", function()
			expect(errorOf({ stats = { ["\255"] = 1 } })).toContain("stats: keys must be valid UTF-8")
			local ok, err = Strata.struct({}):check({ ["\255"] = 1 })
			expect(ok).toBe(false)
			expect(err).toContain("keys must be valid UTF-8")
		end)

		it("rejects cycles", function()
			local loop = {}
			loop.self = loop
			expect(errorOf(loop)).toContain("cycle")
		end)

		it("accepts the same table twice when it isn't a cycle", function()
			local shared = { 1 }
			expect((any:check({ a = shared, b = shared }))).toBe(true)
		end)

		it("rejects functions", function()
			expect(errorOf({ callback = print })).toBe("callback: function can't be stored in a DataStore")
		end)
	end)
end
