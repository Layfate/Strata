--!nonstrict
-- The Roblox type codecs. Runs in Roblox, and in Lune with its Roblox
-- datatypes; the Luau CLI has neither, so it skips these.
local Strata = require("../src")
local Roblox = require("../src/Roblox")

local lib
if typeof(Vector3) == "table" or typeof(Vector3) == "userdata" then
	lib = { Vector3 = Vector3, Vector2 = Vector2, Color3 = Color3, UDim2 = UDim2, CFrame = CFrame }
else
	local ok, lune = pcall(require, "@lune/roblox")
	if ok then
		lib = lune
		Roblox._useDatatypes(lune)
	end
end

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	if lib == nil then
		print("Roblox.spec: skipped (no Roblox datatypes here)")
		return
	end
	local Vector3, Vector2, Color3, UDim2, CFrame = lib.Vector3, lib.Vector2, lib.Color3, lib.UDim2, lib.CFrame

	local function roundTrip(schema, value)
		expect((schema:check(value))).toBe(true)
		local stored = schema:encode(value)
		expect((Strata.any():check(stored))).toBe(true)
		local decoded = schema:decode(stored)
		expect(decoded == value).toBe(true)
		return stored
	end

	describe("Roblox types", function()
		it("vector3 stores { x, y, z }", function()
			expect(roundTrip(Strata.vector3(), Vector3.new(1, 2.5, -3))).toEqual({ 1, 2.5, -3 })
			expect(Strata.vector3():default() == Vector3.zero).toBe(true)
		end)

		it("vector2, color3 and udim2 round-trip", function()
			expect(roundTrip(Strata.vector2(), Vector2.new(4, 5))).toEqual({ 4, 5 })
			expect(roundTrip(Strata.color3(), Color3.new(1, 0.5, 0))).toEqual({ 1, 0.5, 0 })
			expect(roundTrip(Strata.udim2(), UDim2.new(0.5, 10, 0.25, -4))).toEqual({ 0.5, 10, 0.25, -4 })
		end)

		it("cframe keeps position and rotation exactly", function()
			local value = CFrame.new(1, 2, 3) * CFrame.Angles(0.1, 0.2, 0.3)
			local stored = roundTrip(Strata.cframe(), value)
			expect(#stored).toBe(12)
		end)

		it("rejects the wrong type and non-finite components", function()
			local ok, err = Strata.vector3():check(Vector2.new(1, 2))
			expect(ok).toBe(false)
			expect(err).toBe("(root): expected Vector3, got Vector2")
			ok, err = Strata.vector3():check(Vector3.new(0 / 0, 0, 0))
			expect(ok).toBe(false)
			expect(err).toContain("can't be stored")
		end)

		it("takes a default and a validator", function()
			local spawn = Strata.vector3({
				default = Vector3.new(0, 10, 0),
				validate = function(value)
					return value.Y >= 0, "must be above ground"
				end,
			})
			expect(spawn:default() == Vector3.new(0, 10, 0)).toBe(true)
			local ok, err = spawn:check(Vector3.new(0, -1, 0))
			expect(ok).toBe(false)
			expect(err).toBe("(root): must be above ground")
		end)

		it("loads, checks and encodes versioned data that holds them", function()
			local PlayerData = Strata.versioned({
				version = 1,
				schema = Strata.struct({
					spawn = Strata.vector3(),
					color = Strata.fallback(Strata.color3({ default = Color3.new(1, 1, 1) })),
				}),
			})
			local data = PlayerData:assertLoads({ _version = 1, spawn = { 1, 2, 3 }, color = "red" })
			expect(data.spawn == Vector3.new(1, 2, 3)).toBe(true)
			expect(data.color == Color3.new(1, 1, 1)).toBe(true) -- the fallback reset it
			expect((PlayerData:check(data))).toBe(true)
			expect(PlayerData:encode(data)).toEqual({ _version = 1, spawn = { 1, 2, 3 }, color = { 1, 1, 1 } })

			local bad, err = PlayerData:load({ _version = 1, spawn = { 1, 2 } })
			expect(bad).toBeNil()
			expect(err.code).toBe("InvalidData")
			expect(err.message).toContain("spawn: expected Vector3, got table (it can't be decoded")
		end)
	end)
end
