---
sidebar_position: 1
---

# Modeling data

Which schema to reach for, and the trade-offs behind each choice.

## Fields that always exist: give them a default

A field with a default never makes a load fail when it's missing. Old saves just get the default. Numbers default to `0` (or the nearest bound), strings to `""`, booleans to `false`, arrays and maps to `{}`, and a struct to the defaults of its fields. Pass `default` to choose another:

```lua
level = Strata.integer({ min = 1, max = 100, default = 1 }),
```

Defaults are checked when the schema is defined, so `Strata.integer({ min = 1, default = 0 })` errors when the server starts, not when the first player joins.

## Fields that may be missing: `optional`

`Strata.optional(schema)` allows `nil`. Use it when "no value" means something, such as a guild a player hasn't joined. Prefer a default when there's a natural one: `optional` makes every reader handle `nil`.

## A value you'd rather reset than lose a player over: `fallback`

Normally an invalid field makes `load` fail, which keeps the save untouched. That is the right choice for coins and inventories. For settings, a broken value isn't worth kicking anyone over:

```lua
settings = Strata.struct({
	volume = Strata.fallback(Strata.number({ min = 0, max = 1, default = 0.5 })),
}),
```

`fallback` makes `reconcile`, and so `load`, replace an invalid value with its default.

## Lists or lookups: `array` or `map`

- `Strata.array(schema)`: ordered, keys `1..n` with no gaps. Use it for things the player has in order, or that you only loop over.
- `Strata.map(key, value)`: keyed by a string. Use it to look things up by id: `items[itemId]`. DataStores only keep string keys, so the key schema must be a string, a string literal or a string enum.

Bound them (`maxItems`, `maxEntries`): an unbounded list is how saves creep toward the size limit.

## One of several shapes: `tagged`

An inventory item might be a sword or a potion, each with its own fields. Name the tag field, and under it give each variant:

```lua
local Item = Strata.tagged({
	kind = {
		sword = Strata.struct({ damage = Strata.integer({ min = 1, default = 5 }) }),
		potion = Strata.struct({ heals = Strata.integer({ min = 0 }) }),
	},
})
```

The type is `{ kind: "potion", heals: number } | { kind: "sword", damage: number }`, and `if item.kind == "sword" then` narrows it. Strata adds `kind` to each variant, so the variants don't declare it. Each variant keeps its own struct options. `default()` builds the first variant by name, or the one you pass as `{ default = "sword" }`.

## Fixed-length lists: `tuple`

`Strata.tuple({ Strata.number(), Strata.number(), Strata.number() })` is a three-item array such as a position. Its items can't be optional, since a `nil` would leave a gap that a DataStore can't store.

## Fields you didn't declare: `extra`

A struct decides what to do with fields it doesn't declare:

| `extra` | Check | Reconcile |
|---|---|---|
| `"keep"` (default) | allowed, if they can be stored | left alone |
| `"strip"` | allowed, if they can be stored | removed |
| `"reject"` | fail | left alone |

`"keep"` is the safe default: a field written by a newer server, or by code you haven't migrated yet, survives the round trip. Use `"strip"` to clean out fields you've retired. `"reject"` suits small, closed shapes.

## Rules of your own: `validate`

Every number, string, array, map and struct takes a `validate` function. It runs after the built-in checks:

```lua
Strata.integer({ validate = function(value) return value % 5 == 0, "must be a multiple of 5" end })
```

If it errors, the value fails with the error message. It never escapes from `check` or `load`.

## Size

A DataStore key holds at most 4,194,304 bytes. `PlayerData:check` refuses data over `maxSize` (by default, that limit). `PlayerData:size(data)` tells you how close a save is. Set `maxSize` lower if another library saves next to your data, as ProfileStore does.
