--!nonstrict
-- Codecs, with a made-up Point type so this runs outside Roblox.
local Strata = require("../src")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	local Point = {}
	Point.__index = Point
	function Point.new(x, y)
		return setmetatable({ x = x, y = y }, Point)
	end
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
			return Point.new(stored[1], stored[2])
		end,
	})

	local function errorOf(schema, value)
		local ok, err = schema:check(value)
		expect(ok).toBe(false)
		return err
	end

	describe("codec", function()
		it("checks the runtime value", function()
			expect((point:check(Point.new(1, 2)))).toBe(true)
			expect(errorOf(point, 5)).toBe("(root): expected Point, got number 5")
		end)

		it("rejects a value whose stored form couldn't be saved", function()
			expect(errorOf(point, Point.new(0 / 0, 1))).toContain("the Point can't be stored")
		end)

		it("says when it's given the stored form", function()
			expect(errorOf(point, { 1, 2 })).toContain("its stored form; decode it first")
			expect(errorOf(point, { 1 })).toContain("it can't be decoded: (root): expected exactly 2 items, got 1")
		end)

		it("defaults to the decoded stored default, or to `default`", function()
			local value = point:default()
			expect(isPoint(value)).toBe(true)
			expect(value.x).toBe(0)
			local origin = Point.new(3, 4)
			local withDefault = Strata.codec({
				name = "Point",
				stored = Strata.tuple({ Strata.number(), Strata.number() }),
				is = isPoint,
				encode = function(v)
					return { v.x, v.y }
				end,
				decode = function(s)
					return Point.new(s[1], s[2])
				end,
				default = origin,
			})
			local a, b = withDefault:default(), withDefault:default()
			expect(a.x).toBe(3)
			expect(rawequal(a, b)).toBe(false) -- a table default is rebuilt each time
		end)

		it("encodes and decodes through structs, arrays, maps, optionals and tuples", function()
			local Data = Strata.struct({
				home = point,
				path = Strata.array(point),
				named = Strata.map(Strata.string(), point),
				spare = Strata.optional(point),
				pair = Strata.tuple({ point, Strata.string({ default = "x" }) }),
				coins = Strata.integer(),
			})
			local value = {
				home = Point.new(1, 2),
				path = { Point.new(3, 4) },
				named = { spawn = Point.new(5, 6) },
				pair = { Point.new(7, 8), "y" },
				coins = 9,
				legacy = { keep = true },
			}
			local stored = Data:encode(value)
			expect(stored).toEqual({
				home = { 1, 2 },
				path = { { 3, 4 } },
				named = { spawn = { 5, 6 } },
				pair = { { 7, 8 }, "y" },
				coins = 9,
				legacy = { keep = true },
			})
			expect(isPoint(value.home)).toBe(true) -- encode doesn't change its input
			local decoded = Data:decode(stored)
			expect(isPoint(decoded.home)).toBe(true)
			expect(decoded.path[1].y).toBe(4)
			expect(decoded.named.spawn.x).toBe(5)
			expect(decoded.pair[1].x).toBe(7)
			expect(decoded.spare).toBeNil()
			expect((Data:check(decoded))).toBe(true)
			expect(isPoint(stored.home)).toBe(false) -- decode doesn't change its input
		end)

		it("encodes the right variant of a tagged union", function()
			local Marker = Strata.tagged({
				kind = {
					at = Strata.struct({ where = point }),
					none = Strata.struct({}),
				},
			})
			expect(Marker:encode({ kind = "at", where = Point.new(1, 1) })).toEqual({ kind = "at", where = { 1, 1 } })
			expect(Marker:decode({ kind = "at", where = { 2, 3 } }).where.y).toBe(3)
			expect(Marker:encode({ kind = "none" })).toEqual({ kind = "none" })
		end)

		it("leaves what it can't decode for the check, and a fallback resets it", function()
			local Data = Strata.struct({ home = point, spawn = Strata.fallback(point) })
			local decoded = Data:decode({ home = { 1 }, spawn = "nope" })
			expect(decoded.home).toEqual({ 1 })
			expect(errorOf(Data, decoded)).toContain("home: expected Point, got table")
			local reconciled = Data:reconcile(decoded)
			expect(isPoint(reconciled.spawn)).toBe(true)
		end)

		it("schemas without codecs encode to a plain copy", function()
			local Data = Strata.struct({ list = Strata.array(Strata.integer()) })
			local value = { list = { 1, 2 } }
			local stored = Data:encode(value)
			expect(stored).toEqual(value)
			expect(rawequal(stored.list, value.list)).toBe(false)
		end)

		it("refuses to encode a value that isn't valid", function()
			local Data = Strata.struct({ home = point })
			expect(function()
				Data:encode({ home = 5 })
			end).toThrow("home: can't encode number 5 as Point")
		end)

		it("refuses bad definitions", function()
			expect(function()
				Strata.codec({ name = "X", stored = Strata.number(), is = isPoint, encode = print })
			end).toThrow("`decode` must be a function")
			expect(function()
				Strata.codec({ name = "X", stored = point, is = isPoint, encode = print, decode = print })
			end).toThrow("`stored` can't contain a codec")
		end)
	end)

	describe("tuple", function()
		local Pos = Strata.tuple({ Strata.number(), Strata.number(), Strata.integer({ min = 1, default = 1 }) })

		it("checks the length and each item", function()
			expect((Pos:check({ 1.5, 2, 3 }))).toBe(true)
			expect(errorOf(Pos, { 1, 2 })).toBe("(root): expected exactly 3 items, got 2")
			expect(errorOf(Pos, { 1, 2, 0 })).toBe("[3]: must be at least 1, got 0")
			expect(errorOf(Pos, { a = 1 })).toContain("no gaps")
		end)

		it("defaults to each item's default and fills in missing items", function()
			expect(Pos:default()).toEqual({ 0, 0, 1 })
			expect(Pos:reconcile({ 5 })).toEqual({ 5, 0, 1 })
			expect(Pos:reconcile({ 1, 2, 3, 4 })).toEqual({ 1, 2, 3, 4 })
		end)

		it("refuses items that could be nil", function()
			expect(function()
				Strata.tuple({ Strata.number(), Strata.optional(Strata.number()) })
			end).toThrow("item 2 defaults to nil")
			expect(function()
				Strata.tuple({})
			end).toThrow("non-empty list")
		end)
	end)
end
