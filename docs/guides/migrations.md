---
sidebar_position: 2
---

# Versioning and migrations

Every save carries a version, stored in `_version` (or your `versionKey`). When you change the shape of your data, you bump `version` and write a migration from the version before.

## Writing a migration

`migrations[n]` upgrades data from version `n` to `n + 1`. It gets the data and may change it in place, or return a new table:

```lua
migrations = {
	[1] = function(data) -- 1 -> 2: coins renamed to gold
		data.gold = data.coins
		data.coins = nil
	end,
	[2] = function(data) -- 2 -> 3: pets became a map keyed by id
		local byId = {}
		for _, pet in data.pets do
			byId[pet.id] = pet
		end
		data.pets = byId
		return data
	end,
}
```

Rules worth keeping:

- **Write for the data as it was saved.** A migration sees the stored form, before defaults are filled in and before [codecs](roblox-types.md) are decoded. Don't assume a field exists unless that version always wrote it.
- **Don't fill in defaults yourself.** After the last migration, `load` reconciles: missing fields get their defaults. A migration only has to rename, move and convert.
- **Never yield.** Migrations run inside `load`. Keep them plain data work.
- **Sharing is safe.** `data.settings = DEFAULT_SETTINGS` is fine: Strata copies what each migration produces, so players never share a table.
- **Never edit an old migration** once it has shipped. Players may have saved at any version.

If a migration errors, or returns something other than a table, `load` fails with `MigrationFailed` and a traceback, and the save is untouched.

## Checked when the server starts

The migration chain is checked when `Strata.versioned` runs. A missing `migrations[2]`, or a migration out of range, is an error at server start, not when an old player finally rejoins.

## Rolling updates: `NewerVersion`

During a deploy, old and new servers run side by side. A player who joined a new server and then lands on an old one has data the old server doesn't understand. `load` refuses it with `NewerVersion`. Don't save, and don't overwrite it: kick the player with a "please rejoin" message, and they'll get a new server.

## Adopting Strata in a game that already has saves

Existing saves have no version field. Set `unversionedAs = 0` and write `migrations[0]` to turn the old format into version 1:

```lua
Strata.versioned({
	version = 1,
	unversionedAs = 0,
	schema = ...,
	migrations = {
		[0] = function(data) -- the old, unversioned format
			data.coins = data.Cash
			data.Cash = nil
		end,
	},
})
```

Without `unversionedAs`, data with no version is refused with `MissingVersion`, which protects you from loading something that was never yours.

## Retiring old versions: `firstVersion`

Once no saves older than version 5 remain (or you've decided not to support them), set `firstVersion = 5` and delete migrations 1 to 4. Older saves are then refused with `BadVersion`, never loaded wrong.

## Testing migrations

Keep a real save from each version as a fixture, and check that it still loads into what you expect. `assertLoads` works in any test framework because it errors on failure:

```lua
PlayerData:assertLoads(
	{ _version = 1, Cash = 50 },
	{ gold = 50, pets = {} }
)
```

It errors with the `LoadError` if the load fails. Otherwise it errors naming the first field that differs, such as `gold: expected number 50, got nil`. The version field is compared only if `expected` includes it.
