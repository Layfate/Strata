---
sidebar_position: 3
---

# Roblox types and codecs

DataStores save JSON, so they can't hold a `Vector3`, a `Color3` or a `CFrame`. Strata can keep them in your data anyway: it stores each one as numbers and turns it back into the Roblox type when the data loads.

## Built-in types

| Builder | Type | Stored as | Default |
|---|---|---|---|
| `Strata.vector3(opts?)` | `Vector3` | `{ x, y, z }` | `Vector3.zero` |
| `Strata.vector2(opts?)` | `Vector2` | `{ x, y }` | `Vector2.zero` |
| `Strata.color3(opts?)` | `Color3` | `{ r, g, b }` | black |
| `Strata.udim2(opts?)` | `UDim2` | `{ xScale, xOffset, yScale, yOffset }` | `UDim2.new(0, 0, 0, 0)` |
| `Strata.cframe(opts?)` | `CFrame` | its 12 components | `CFrame.identity` |

Each takes `default` and `validate`:

```lua
spawn = Strata.vector3({
	default = Vector3.new(0, 10, 0),
	validate = function(position) return position.Y >= 0, "must be above ground" end,
}),
```

`check` makes sure the value is of the right type *and* that it can be stored, so a `Vector3` with a NaN component is refused with its path.

## The one rule: encode before saving

`load` decodes for you. On the way out, save `PlayerData:encode(data)`, not `data`:

```lua
local data = PlayerData:load(saved)   -- data.spawn is a Vector3
store:SetAsync(key, PlayerData:encode(data)) -- saved as { 0, 10, 0 }
```

Schemas without codecs don't need this, because their data is already in the form to save. `encode` still returns a fresh, version-stamped copy, so calling it always is a good habit.

Migrations see the stored form (`{ 0, 10, 0 }`), since they run before decoding.

## Corrupted values

Saved data that can't be decoded, such as `{ 1, 2 }` where a `Vector3` belongs, is left as it is, and `check` reports it: `spawn: expected Vector3, got table (it can't be decoded: (root): expected exactly 3 items, got 2)`. Wrap the field in `fallback` to reset it to the default instead of failing the load.

## Your own types: `Strata.codec`

A codec teaches Strata a type it can't store directly:

```lua
local Point = {}
Point.__index = Point
function Point.new(x, y) return setmetatable({ x = x, y = y }, Point) end

local point = Strata.codec({
	name = "Point", -- for errors: "expected Point, got table"
	stored = Strata.tuple({ Strata.number(), Strata.number() }), -- the stored form
	is = function(value) return getmetatable(value) == Point end,
	encode = function(p) return { p.x, p.y } end,
	decode = function(stored) return Point.new(stored[1], stored[2]) end,
	default = Point.new(0, 0), -- optional: defaults to decode(stored:default())
	validate = nil,            -- optional, as on other schemas
})
```

- `stored` is a schema for the stored form. `decode` only ever sees values that pass it.
- `encode` must return something `stored` accepts. `check` encodes the value to make sure.
- `stored` can't contain another codec.
- A table `default` is rebuilt on every call (`decode(encode(default))`), so players never share it.

The type of the schema is inferred from `decode`, so `typeof(point.Type)` is `Point`.
