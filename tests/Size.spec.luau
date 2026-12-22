--!nonstrict
-- Strata.size: the estimated size of a value once saved as JSON. Under Lune
-- it's also compared with a real JSON encoder.
local Strata = require("../src")

local hasSerde, serde = pcall(require, "@lune/serde")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	local samples = {
		{ "true", true },
		{ "false", false },
		{ "integer", 12345 },
		{ "negative", -7 },
		{ "fraction", 0.5 },
		{ "large integer", 2 ^ 53 },
		{ "string", "hello" },
		{ "quotes and backslashes", 'say "hi" \\ bye' },
		{ "newline and tab", "a\nb\tc" },
		{ "empty table", {} },
		{ "array", { 1, 2, 3 } },
		{ "dictionary", { a = 1, bb = "x" } },
		{ "nested", { pets = { { name = "Rex", level = 2 }, { name = "Mia", level = 10 } }, coins = 500 } },
	}

	describe("size", function()
		it("measures each kind of value", function()
			expect(Strata.size(true)).toBe(4)
			expect(Strata.size(false)).toBe(5)
			expect(Strata.size(12345)).toBe(5)
			expect(Strata.size(2 ^ 53)).toBe(16)
			expect(Strata.size("hello")).toBe(7)
			expect(Strata.size('a"b')).toBe(6)
			expect(Strata.size("\1")).toBe(8)
			expect(Strata.size({})).toBe(2)
			expect(Strata.size({ 1, 2, 3 })).toBe(7)
			expect(Strata.size({ a = 1 })).toBe(7)
			expect(Strata.size({ a = 1, b = true })).toBe(16)
		end)

		it("never undercounts -0, which encoders write as -0.0", function()
			expect(Strata.size(-0)).toBe(4)
			expect(Strata.size(0)).toBe(1)
		end)

		it("counts UTF-8 bytes", function()
			expect(Strata.size("é")).toBe(4)
		end)

		it("refuses values that can't be stored", function()
			expect(function()
				Strata.size({ f = print })
			end).toThrow("function can't be stored")
			local loop = {}
			loop.self = loop
			expect(function()
				Strata.size(loop)
			end).toThrow("cycle")
		end)

		if hasSerde then
			it("matches a real JSON encoder", function()
				for _, sample in samples do
					local name, value = sample[1], sample[2]
					local json = serde.encode("json", value)
					if Strata.size(value) ~= #json then
						error(("%s: estimated %d, encoded %d (%s)"):format(name, Strata.size(value), #json, json))
					end
				end
			end)
		end
	end)
end
