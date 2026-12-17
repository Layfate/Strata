--!nonstrict
local Strata = require("../src")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	-- v1: { gold }
	-- v2: gold renamed to coins
	-- v3: pets added, coins can't go negative
	local function makePlayerData()
		return Strata.versioned({
			version = 3,
			schema = Strata.struct({
				coins = Strata.integer({ min = 0 }),
				pets = Strata.array(Strata.struct({
					name = Strata.string(),
					level = Strata.integer({ min = 1, default = 1 }),
				})),
			}),
			migrations = {
				[1] = function(data)
					data.coins = data.gold
					data.gold = nil
					return data
				end,
				[2] = function(data)
					data.coins = math.max(data.coins, 0)
				end,
			},
		})
	end

	describe("load", function()
		it("gives a new player the default, stamped with the version", function()
			local PlayerData = makePlayerData()
			expect(PlayerData:load(nil)).toEqual({ coins = 0, pets = {}, _version = 3 })
			expect(PlayerData:load({})).toEqual({ coins = 0, pets = {}, _version = 3 })
		end)

		it("runs every migration in order", function()
			local data, err = makePlayerData():load({ _version = 1, gold = -5 })
			expect(err).toBeNil()
			expect(data).toEqual({ coins = 0, pets = {}, _version = 3 })
		end)

		it("loads current data unchanged, filling in missing fields", function()
			local data = makePlayerData():load({ _version = 3, coins = 10, pets = { { name = "Rex" } } })
			expect(data).toEqual({ coins = 10, pets = { { name = "Rex", level = 1 } }, _version = 3 })
		end)

		it("never changes the table it was given", function()
			local raw = { _version = 1, gold = 4 }
			makePlayerData():load(raw)
			expect(raw).toEqual({ _version = 1, gold = 4 })
		end)

		it("refuses data from a newer version", function()
			local data, err = makePlayerData():load({ _version = 4, coins = 1 })
			expect(data).toBeNil()
			expect(err.code).toBe("NewerVersion")
			expect(err.version).toBe(4)
		end)

		it("refuses unversioned data unless unversionedAs is set", function()
			local _, err = makePlayerData():load({ gold = 1 })
			expect(err.code).toBe("MissingVersion")

			local Legacy = Strata.versioned({
				version = 1,
				unversionedAs = 0,
				schema = Strata.struct({ coins = Strata.integer() }),
				migrations = {
					[0] = function(data)
						return { coins = data.Cash or 0 }
					end,
				},
			})
			expect(Legacy:load({ Cash = 12 })).toEqual({ coins = 12, _version = 1 })
		end)

		it("refuses bad version values", function()
			local PlayerData = makePlayerData()
			expect(select(2, PlayerData:load({ _version = "3" })).code).toBe("BadVersion")
			expect(select(2, PlayerData:load({ _version = 2.5 })).code).toBe("BadVersion")
			expect(select(2, PlayerData:load({ _version = 0 })).code).toBe("BadVersion")
		end)

		it("reports a migration that errors", function()
			local Broken = Strata.versioned({
				version = 2,
				schema = Strata.struct({ a = Strata.integer() }),
				migrations = {
					[1] = function()
						error("boom")
					end,
				},
			})
			local data, err = Broken:load({ _version = 1, a = 1 })
			expect(data).toBeNil()
			expect(err.code).toBe("MigrationFailed")
			expect(err.message).toContain("migration 1 -> 2 errored")
			expect(err.message).toContain("boom")
		end)

		it("reports a migration that returns something other than a table", function()
			local Broken = Strata.versioned({
				version = 2,
				schema = Strata.struct({ a = Strata.integer() }),
				migrations = {
					[1] = function()
						return 5
					end,
				},
			})
			local _, err = Broken:load({ _version = 1, a = 1 })
			expect(err.code).toBe("MigrationFailed")
			expect(err.message).toContain("returned a number")
		end)

		it("reports data that doesn't fit the schema after migrating", function()
			local _, err = makePlayerData():load({ _version = 3, coins = "lots" })
			expect(err.code).toBe("InvalidData")
			expect(err.message).toBe('coins: expected integer, got string "lots"')
		end)

		it("reports a validator that errors instead of erroring itself", function()
			local Broken = Strata.versioned({
				version = 1,
				schema = Strata.struct({
					a = Strata.integer({
						validate = function(value)
							return value == 0 or error("boom")
						end,
					}),
				}),
			})
			local data, err = Broken:load({ _version = 1, a = 1 })
			expect(data).toBeNil()
			expect(err.code).toBe("InvalidData")
			expect(err.message).toContain("a: validate errored")
			expect(err.message).toContain("boom")
		end)

		it("never shares a migration's tables between players", function()
			local DEFAULTS = { music = true }
			local Shared = Strata.versioned({
				version = 3,
				schema = Strata.struct({ settings = Strata.struct({ music = Strata.boolean() }) }),
				migrations = {
					[1] = function(data)
						data.settings = DEFAULTS
					end,
					[2] = function(data)
						data.settings.music = false
					end,
				},
			})
			local one = Shared:load({ _version = 1 })
			local two = Shared:load({ _version = 1 })
			expect(one.settings == two.settings).toBe(false)
			expect(DEFAULTS).toEqual({ music = true })
		end)

		it("reports a migration that makes a cycle", function()
			local Cyclic = Strata.versioned({
				version = 2,
				schema = Strata.struct({}),
				migrations = {
					[1] = function(data)
						data.self = data
					end,
				},
			})
			local _, err = Cyclic:load({ _version = 1 })
			expect(err.code).toBe("MigrationFailed")
			expect(err.message).toContain("cycle")
		end)

		it("refuses saved data that isn't a table", function()
			local _, err = makePlayerData():load("hello")
			expect(err.code).toBe("NotATable")
		end)

		it("works with extra = 'reject' on the root struct", function()
			local Strict = Strata.versioned({
				version = 1,
				schema = Strata.struct({ a = Strata.integer() }, { extra = "reject" }),
			})
			local data, err = Strict:load({ _version = 1, a = 2 })
			expect(err).toBeNil()
			expect((Strict:check(data))).toBe(true)
		end)
	end)

	describe("check", function()
		it("passes loaded data and fails stale or broken data", function()
			local PlayerData = makePlayerData()
			local data = PlayerData:load(nil)
			expect((PlayerData:check(data))).toBe(true)

			data.coins = -1
			local ok, err = PlayerData:check(data)
			expect(ok).toBe(false)
			expect(err).toBe("coins: must be at least 0, got -1")

			local stale, staleErr = PlayerData:check({ coins = 1, pets = {}, _version = 2 })
			expect(stale).toBe(false)
			expect(staleErr).toContain("expected version 3")
		end)
	end)

	describe("config", function()
		it("fails at definition time when a migration is missing", function()
			expect(function()
				Strata.versioned({
					version = 3,
					schema = Strata.struct({}),
					migrations = { [1] = function() end },
				})
			end).toThrow("missing migrations[2]")
		end)

		it("fails on migrations outside the version range", function()
			expect(function()
				Strata.versioned({
					version = 2,
					schema = Strata.struct({}),
					migrations = {
						[1] = function() end,
						[5] = function() end,
					},
				})
			end).toThrow("migrations[5] is out of range")
		end)

		it("only accepts a struct schema", function()
			expect(function()
				Strata.versioned({ version = 1, schema = Strata.integer() })
			end).toThrow("must be a Strata.struct")
		end)

		it("firstVersion drops support for old saves", function()
			local Trimmed = Strata.versioned({
				version = 3,
				firstVersion = 2,
				schema = Strata.struct({ a = Strata.integer() }),
				migrations = { [2] = function() end },
			})
			expect(select(2, Trimmed:load({ _version = 1, a = 1 })).code).toBe("BadVersion")
			expect(Trimmed:load({ _version = 2, a = 1 })).toEqual({ a = 1, _version = 3 })
		end)
	end)
end
