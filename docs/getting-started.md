---
sidebar_position: 1
---

# Getting started

This page takes you from nothing to player data that loads, upgrades and saves safely. It takes about ten minutes.

## Install

With Wally, add Strata to `wally.toml` and run `wally install`:

```toml
[dependencies]
Strata = "layfate/strata@0.2.1"
```

With pesde, run `pesde add zense/strata`. Or download `Strata.rbxm` from the [latest release](https://github.com/Layfate/Strata/releases/latest) and put it in `ReplicatedStorage`.

Strata's inferred types need **Luau's new type solver**. At runtime it works with either solver.

## 1. Describe your data

Make a ModuleScript, say `ServerScriptService.PlayerData`, that declares the shape of a save:

```lua
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Strata = require(ReplicatedStorage.Packages.Strata)

local PlayerData = Strata.versioned({
	version = 1,
	schema = Strata.struct({
		coins = Strata.integer({ min = 0 }),
		pets = Strata.array(Strata.struct({
			name = Strata.string({ maxLength = 20, default = "Pet" }),
			level = Strata.integer({ min = 1, max = 100, default = 1 }),
		}), { maxItems = 100 }),
	}),
})

export type PlayerData = typeof(PlayerData.Type)
return PlayerData
```

That one declaration is the type (`PlayerData`), the defaults (`coins = 0`, `pets = {}`), the validation, and the starting point for future versions.

## 2. Load

Whatever reads your DataStore gives you a table, or `nil` for a new player. Hand it to `load`:

```lua
local data, err = PlayerData:load(saved)
if data == nil then
	warn(err.code, err.message)
	-- Don't save: `saved` is untouched, and saving nothing keeps it that way.
	player:Kick("Your data couldn't be loaded. Please rejoin.")
	return
end
data.coins += 10 -- `data` is typed: data.coins is a number
```

`load` never changes `saved`. A new player gets the defaults, fields added since the last save are filled in, and anything that doesn't fit the schema is refused with the path to the problem, such as `pets[3].level: must be at least 1, got 0`.

## 3. Save

Check the data before you write it, so a bug can't save something broken:

```lua
local ok, problem = PlayerData:check(data)
if not ok then
	warn("not saving invalid data:", problem)
	return
end
store:SetAsync(key, PlayerData:encode(data))
```

`check` also refuses data too big for a DataStore key. `encode` returns a fresh copy with the version stamped, and converts any [Roblox types](guides/roblox-types.md) to numbers.

Using ProfileStore? See [ProfileStore](guides/profilestore.md) for the complete pattern.

## 4. Change the shape later

When you change the data, bump `version` and add a migration from the old version:

```lua
local PlayerData = Strata.versioned({
	version = 2,
	schema = Strata.struct({
		gold = Strata.integer({ min = 0 }), -- was `coins`
		pets = ...,
	}),
	migrations = {
		[1] = function(data) -- upgrades version 1 to version 2
			data.gold = data.coins
			data.coins = nil
		end,
	},
})
```

Players who saved at version 1 are upgraded when they next join. Players already on version 2 load as they are. See [Versioning and migrations](guides/migrations.md) for rolling updates, adopting Strata in a game that already has saves, and testing migrations.

## Next

- [Modeling data](guides/modeling.md): which schema to use for what.
- [API reference](api.md): every function, option and error.
