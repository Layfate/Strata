# Strata

[![CI](https://github.com/Layfate/Strata/actions/workflows/ci.yml/badge.svg)](https://github.com/Layfate/Strata/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Layfate/Strata)](https://github.com/Layfate/Strata/releases/latest)
[![Wally](https://img.shields.io/badge/wally-layfate%2Fstrata-ad4646)](https://wally.run/package/layfate/strata)
[![pesde](https://img.shields.io/badge/pesde-zense%2Fstrata-f19d1e)](https://pesde.dev/packages/zense/strata)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

Typed, versioned schemas for Roblox player data.

Declare the shape of your data **once**. From that one declaration you get:

- **the Luau type**: `typeof(PlayerData.Type)`, with no separate type to keep in sync
- **defaults** for new players and for fields you add later
- **validation that knows DataStores**: it reports the path to the bad field (`pets[2].level: must be at least 1, got 0`) and refuses NaN, invalid UTF-8, mixed tables and cycles
- **versioned migrations** that run in order, never change the original data, and refuse data saved by a newer server
- **tagged unions** (`{ kind: "sword", damage: number } | { kind: "potion", heals: number }`) that narrow when you check the tag
- **Roblox types** such as `Vector3`, `Color3` and `CFrame`, stored as numbers and decoded for you
- **a size check** that catches data too big for a DataStore before the save fails

Strata is plain Luau with no dependencies, and it never touches DataStores. Use it with ProfileStore, your own DataStore code, or anything else that hands you a table.

**[Getting started](docs/getting-started.md)** · [Guides](docs/guides) · [API reference](docs/api.md) · [FAQ](docs/faq.md)

```lua
local Strata = require(ReplicatedStorage.Packages.Strata)

local PlayerData = Strata.versioned({
	version = 2,
	schema = Strata.struct({
		coins = Strata.integer({ min = 0 }),
		pets = Strata.array(Strata.struct({
			name = Strata.string({ maxLength = 20, default = "Pet" }),
			level = Strata.integer({ min = 1, max = 100, default = 1 }),
		}), { maxItems = 100 }),
		settings = Strata.struct({
			music = Strata.fallback(Strata.boolean({ default = true })),
		}),
	}),
	migrations = {
		[1] = function(data) -- version 1 stored coins as "Cash"
			data.coins = data.Cash
			data.Cash = nil
			return data
		end,
	},
})
export type PlayerData = typeof(PlayerData.Type)
-- { coins: number, pets: { { name: string, level: number } }, settings: { music: boolean } }

local data, err = PlayerData:load(profile.Data)
if data == nil then
	warn(err.code, err.message) -- e.g. "NewerVersion", "InvalidData"
end
```

## Why Strata

Most games describe player data three times: a template table for defaults, a type annotation for the editor, and scattered `if` checks (or none) before saving. The three drift apart, and the drift shows up as wiped coins, `nil` errors in old saves, and data an old server overwrote mid-update. Strata makes the description one thing:

- **One source of truth.** The schema *is* the type (inferred with type functions, so nothing to keep in sync), the defaults and the validation.
- **Built around DataStores, not generic JSON.** It knows what a DataStore can't keep (NaN, invalid UTF-8, mixed tables, number keys, values over the 4 MB limit) and catches it before the save, with the path to the problem.
- **Safe under change.** Versioned migrations, checked when the server starts. Data from a newer server is refused, never overwritten. A failed load leaves the save untouched.
- **Roblox types, stored properly.** `Vector3`, `CFrame` and friends go in your schema and come back as themselves.
- **Tested hard.** Unit tests, type tests that must fail, and property tests that throw thousands of random and corrupted saves at every schema and at `load`, on the Luau CLI and on Lune.

## Install

**Wally**

```toml
[dependencies]
Strata = "layfate/strata@0.2.1"
```

**pesde**

```sh
pesde add zense/strata
```

**Manually:** download `Strata.rbxm` from the [latest release](https://github.com/Layfate/Strata/releases/latest) and put it in `ReplicatedStorage`.

### Requirements

- **Luau's new type solver**, for the inferred types. Strata uses type functions, which the old solver doesn't support. At runtime it works either way.
- Strata's modules use string requires (`require("./Util")`), which Roblox supports.

## Schemas

Every builder returns a schema with:

| Method | What it does |
|---|---|
| `schema:check(value)` | `true`, or `false` and an error naming the path to the bad value |
| `schema:assert(value)` | Returns `value`, or errors with the same message |
| `schema:default()` | A fresh default value (a new table every call) |
| `schema:checkAll(value)` | Every error, not just the first. Empty when the value is valid |
| `schema:reconcile(value)` | Fills in missing fields with their defaults, in place. Wrong values are left for `check` to report |
| `schema:encode(value)` | A copy in the form to save, with [codecs](#roblox-types-and-codecs) encoded |
| `schema:decode(stored)` | A copy of saved data with codecs decoded. It isn't checked: call `check` after |
| `schema.Type` | Type-only: `typeof(schema.Type)` is the value's type |

| Builder | Type | Default | Options |
|---|---|---|---|
| `Strata.number(opts?)` | `number` | `0`, or the nearest bound | `min`, `max`, `default`, `validate` |
| `Strata.integer(opts?)` | `number` | `0`, or the nearest bound | `min`, `max`, `default`, `validate` |
| `Strata.string(opts?)` | `string` | `""` | `minLength`, `maxLength` (characters), `pattern`, `default`, `validate` |
| `Strata.boolean(opts?)` | `boolean` | `false` | `default` |
| `Strata.literal(value)` | the value's type | `value` | |
| `Strata.enum(values, opts?)` | the values' type | the first value | `default` |
| `Strata.optional(schema)` | `T?` | `nil` | |
| `Strata.array(schema, opts?)` | `{ T }` | `{}` | `minItems`, `maxItems`, `default`, `validate` |
| `Strata.map(key, value, opts?)` | `{ [K]: V }` | `{}` | `maxEntries`, `default`, `validate` |
| `Strata.struct(fields, opts?)` | inferred from the fields | each field's default | `extra`, `validate` |
| `Strata.tagged({ [tag] = variants }, opts?)` | a union of the variants | the first variant by name | `default` |
| `Strata.tuple({ schemas })` | `{ A \| B }` | each item's default | |
| `Strata.fallback(schema)` | `T` | the schema's | |
| `Strata.any()` | `any` | `nil` | |
| `Strata.vector3(opts?)`, `vector2`, `color3`, `udim2`, `cframe` | the Roblox type | the type's zero | `default`, `validate` |
| `Strata.codec(definition)` | your type | `decode(stored:default())` | |

- **Defaults are checked when the schema is defined.** `Strata.integer({ min = 1, default = 0 })` errors right away, not when the first player joins.
- **`validate`** runs after the built-in checks: `function(value) return value % 2 == 0, "must be even" end`. If it errors, the value fails the check.
- **`struct` `extra`** controls fields the schema doesn't declare: `"keep"` (the default) allows them if they can be stored, `"strip"` also allows them if they can be stored but removes them in `reconcile`, and `"reject"` fails the check.
- **`fallback`** makes `reconcile` replace an invalid value with the default instead of failing the load. Use it for data you'd rather reset than lose a player over, such as settings.
- **`map`** keys must be strings (a string, a string literal or a string enum), because DataStores only keep string keys.
- **`tuple`** is a fixed-length array whose items each have a schema, such as `{ x, y, z }`. Its items can't be optional, since a `nil` would leave a gap. `reconcile` fills in missing trailing items.
- **`any`** accepts any value a DataStore can store. Nothing about its shape is checked.

### Tagged unions

When a value is one of several shapes, such as an inventory item, use `Strata.tagged`. Name the tag field, and under it give a struct for each variant. Strata adds the tag field to each variant, so the variants don't declare it:

```lua
local Item = Strata.tagged({
	kind = {
		sword = Strata.struct({ damage = Strata.integer({ min = 1, default = 5 }) }),
		potion = Strata.struct({ heals = Strata.integer({ min = 0 }), uses = Strata.integer({ default = 3 }) }),
	},
})
type Item = typeof(Item.Type)
-- { kind: "potion", heals: number, uses: number } | { kind: "sword", damage: number }

local function describe(item: Item)
	if item.kind == "sword" then
		print(item.damage) -- narrowed: `item` is a sword here
	end
end
```

- `check` reads the tag, then checks the fields of that variant: `inventory[3].damage: must be at least 1, got 0`. An unknown tag is reported at the tag: `inventory[4].kind: expected one of "potion", "sword", got string "shield"`.
- `reconcile` fills in the defaults of the variant the tag names. Wrap the union in `fallback` to reset an item with an unknown tag instead of failing the load.
- `default()` builds the first variant by name. Pass `{ default = "sword" }` to choose.
- Each variant keeps its own struct options (`extra`, `validate`).

The tag field is a key (`kind = { ... }`) rather than a string argument because that lets Luau infer `kind: "sword"` instead of `kind: string`, and that is what makes narrowing work.

### Roblox types and codecs

DataStores can't store a `Vector3`. Strata can keep one in your data anyway: it stores the value as numbers and turns it back into a `Vector3` when the data loads.

| Builder | Stored as |
|---|---|
| `Strata.vector3(opts?)` | `{ x, y, z }` |
| `Strata.vector2(opts?)` | `{ x, y }` |
| `Strata.color3(opts?)` | `{ r, g, b }` |
| `Strata.udim2(opts?)` | `{ xScale, xOffset, yScale, yOffset }` |
| `Strata.cframe(opts?)` | its 12 components, so it comes back exactly |

```lua
local PlayerData = Strata.versioned({
	version = 1,
	schema = Strata.struct({
		spawn = Strata.vector3({ default = Vector3.new(0, 10, 0) }),
		color = Strata.fallback(Strata.color3()),
	}),
})

local data = PlayerData:load(profile.Data) -- data.spawn is a Vector3
local stored = PlayerData:encode(data)     -- stored.spawn is { 0, 10, 0 }
```

**Data that holds a codec must be encoded before it's saved.** `load` decodes it, and `PlayerData:encode(data)` (or `schema:encode(value)`) gives you the form to save. Schemas without codecs don't need this: their data is already in the form to save. Migrations always see the stored form.

For a type of your own, use `Strata.codec`:

```lua
local point = Strata.codec({
	name = "Point",                                            -- for errors: "expected Point, got table"
	stored = Strata.tuple({ Strata.number(), Strata.number() }), -- the stored form
	is = function(value) return getmetatable(value) == Point end,
	encode = function(point) return { point.x, point.y } end,
	decode = function(stored) return Point.new(stored[1], stored[2]) end,
	default = Point.new(0, 0), -- optional; defaults to decode(stored:default())
})
```

`check` makes sure the value is a `Point` and that its encoded form can be stored, so a `Vector3` with a NaN component is caught. Saved data that can't be decoded is left as it is for the check to report, or for a `fallback` to reset.

### What "storable" means

DataStores save JSON. Strata refuses, with the path, anything that wouldn't survive the trip:

- NaN and ±infinity
- strings and keys that aren't valid UTF-8
- integers beyond 2^53, which lose precision (`Strata.integer` only)
- tables that mix array and dictionary keys, arrays with gaps, and non-string dictionary keys
- cycles, functions and Roblox types such as `Vector3` (use a [codec](#roblox-types-and-codecs))

`Strata.size(value)` estimates how many bytes a storable value takes once saved. A DataStore key holds at most `Strata.DATASTORE_LIMIT` (4,194,304) bytes.

## Versioned data

```lua
local PlayerData = Strata.versioned({
	schema = Strata.struct({ ... }), -- the current shape; must be a struct
	version = 3,                     -- the current version
	migrations = {                   -- migrations[n] upgrades version n to n + 1
		[1] = function(data) ... end,
		[2] = function(data) ... end,
	},
	firstVersion = 1,     -- optional: the oldest version still accepted
	unversionedAs = nil,  -- optional: treat data with no version as this version
	versionKey = "_version", -- optional: where the version is stored
	maxSize = 4194304,       -- optional: the most bytes the saved data may take
})
```

`PlayerData:load(raw)` returns `data` or `nil, LoadError`. It **never changes `raw`**: it works on a copy.

1. `nil` or `{}` is a new player and gets `PlayerData:new()`.
2. It reads the version. **Data from a newer version than this server knows is refused** (`NewerVersion`), so an old server can't overwrite it during a rolling update.
3. It runs each migration in order. A migration may change `data` in place or return a new table. The result is copied, so it can safely contain a shared table such as `DEFAULT_SETTINGS`.
4. It decodes [codecs](#roblox-types-and-codecs), such as `{ 1, 2, 3 }` into a `Vector3`.
5. It reconciles, filling in missing fields with their defaults.
6. It checks the result against the schema.
7. It stamps the current version and returns the data.

| `err.code` | Meaning |
|---|---|
| `NotATable` | The saved value isn't a table |
| `MissingVersion` | The data has no version and `unversionedAs` isn't set |
| `BadVersion` | The version isn't an integer, or is older than `firstVersion` |
| `NewerVersion` | The data was saved by a newer version. Don't save over it |
| `MigrationFailed` | A migration errored or returned something other than a table. The message includes the traceback |
| `InvalidData` | After migrating, the data doesn't fit the schema. The message names the field, and `err.errors` lists every error |

The migration chain is checked when the server starts: a missing `migrations[2]` is an error at definition time, not when an old player finally rejoins.

Before you save:

| Method | What it does |
|---|---|
| `PlayerData:check(data)` | `true`, or `false` and the first problem: the wrong version, an invalid field, or data bigger than `maxSize` |
| `PlayerData:checkAll(data)` | Every problem. Empty when the data is valid |
| `PlayerData:encode(data)` | A new table to save: codecs encoded and the version stamped |
| `PlayerData:size(data)` | An estimate of the saved size in bytes |

`maxSize` defaults to the DataStore limit. If a library saves other things next to your data (ProfileStore keeps metadata in the same key), set it lower to leave room for them.

### Testing migrations

`PlayerData:assertLoads(raw, expected?)` loads `raw` and returns the data. It errors with the `LoadError` if the load fails, and with the first field that differs if the data doesn't match `expected`. It works in any test framework. Keep a real save from each old version and check that it still loads:

```lua
PlayerData:assertLoads(
	{ _version = 1, Cash = 50 },
	{ coins = 50, pets = {}, settings = { music = true } }
)
-- If migrations[1] forgot to move Cash, this errors:
-- [Strata] assertLoads: the loaded data differs from `expected` at coins: expected number 50, got number 0
```

The version field is compared only if `expected` includes it.

**Adding Strata to a game that already has saves?** Set `unversionedAs = 0` and write `migrations[0]` to turn the old format into version 1.

### With ProfileStore

Give ProfileStore an empty template, so Strata owns the defaults:

```lua
local store = ProfileStore.New("PlayerData", {})

local profile = store:StartSessionAsync(tostring(player.UserId), { Cancel = ... })
local data, err = PlayerData:load(profile.Data)
if data == nil then
	-- profile.Data is untouched, so ending the session saves it exactly as it was.
	profile:EndSession()
	player:Kick("Your data couldn't be loaded. Please rejoin.")
	return
end
profile.Data = data
```

If your schema uses [codecs](#roblox-types-and-codecs), keep the decoded data yourself and hand ProfileStore the encoded form before each save. `OnSave` fires right before every save, including the last one. Don't yield in the handler:

```lua
profile.OnSave:Connect(function()
	profile.Data = PlayerData:encode(data)
end)
```

There's a complete script in [`examples/ProfileStore.server.luau`](examples/ProfileStore.server.luau).

## Stability

Strata follows [Semantic Versioning](https://semver.org/). Before 1.0, a minor version (0.x.0) may change behavior, and the [changelog](CHANGELOG.md) lists every such change under its version. Patch versions only fix bugs. The save format is part of the contract: data saved with any version loads in later ones, and a release that changed that would say so.

## Development

Install the toolchain with [Rokit](https://github.com/rojo-rbx/rokit) by running `rokit install`, then:

```sh
lune run tests/run                         # tests (or: luau tests/run.luau)
stylua --check src tests examples bench    # format
selene src tests examples bench            # lint
scripts/check-types.sh globalTypes.d.luau  # types, including the tests that must fail
lune run bench/run                         # benchmark a large save
rojo serve dev.project.json                # the example in Studio
```

`check-types.sh` needs the Roblox type definitions from [luau-lsp](https://github.com/JohnnyMorganz/luau-lsp/blob/main/scripts/globalTypes.d.luau). CI runs all of these on every push and pull request.

See [CONTRIBUTING.md](CONTRIBUTING.md) for how to propose changes.

**Releasing:** bump the version in `src/init.luau`, `wally.toml` and `pesde.toml`, add a `CHANGELOG.md` section, and push a `vX.Y.Z` tag. The release workflow builds `Strata.rbxm`, creates the GitHub release and publishes to Wally and pesde when the `WALLY_TOKEN` and `PESDE_TOKEN` secrets are set.

## License

MIT
