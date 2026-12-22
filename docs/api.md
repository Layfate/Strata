---
sidebar_position: 3
---

# API reference

Everything Strata exports. `Strata` is `require(path.to.Strata)`.

## Schema methods

Every builder returns a `Schema<T>` with these methods.

| Method | Returns | |
|---|---|---|
| `schema:check(value)` | `boolean, string?` | `true`, or `false` and the first error, naming its path: `pets[2].level: must be at least 1, got 0`. Never throws |
| `schema:checkAll(value)` | `{ string }` | Every error, in order. Empty when the value is valid. Its first error is the one `check` returns |
| `schema:assert(value)` | `T` | `value`, or errors with `[Strata] ` and the first error |
| `schema:default()` | `T` | A fresh default. Tables are new on every call |
| `schema:reconcile(value)` | `T` | Fills in missing fields with their defaults, in place, and returns the value. Wrong values are left for `check`, except under `fallback` |
| `schema:encode(value)` | `any` | A copy in the form to save, with codecs encoded. Check the value first |
| `schema:decode(stored)` | `T` | A copy of saved data with codecs decoded. It isn't checked: call `check` after |
| `schema.Type` | | Type-only, `nil` at runtime: `typeof(schema.Type)` is `T` |
| `schema.kind` | `string` | `"number"`, `"struct"` and so on |

## Builders

### Primitives

| Builder | Type | Default | Options |
|---|---|---|---|
| `Strata.number(opts?)` | `number` | `0`, or the nearest bound | `min`, `max`, `default`, `validate` |
| `Strata.integer(opts?)` | `number` | `0`, or the nearest bound | `min`, `max`, `default`, `validate` |
| `Strata.string(opts?)` | `string` | `""` | `minLength`, `maxLength`, `pattern`, `default`, `validate` |
| `Strata.boolean(opts?)` | `boolean` | `false` | `default` |
| `Strata.literal(value)` | the value's type | `value` | |
| `Strata.enum(values, opts?)` | the values' type | the first value | `default` |
| `Strata.any()` | `any` | `nil` | |

- Numbers must be finite. `integer` also refuses fractions and values beyond 2^53, which lose precision.
- `string` lengths count characters (UTF-8 code points), not bytes. `pattern` is a Luau pattern the value must match, such as `"^%w+$"`. Strings must be valid UTF-8.
- `literal` and `enum` values are strings, numbers or booleans. `enum` refuses duplicates.
- `any` accepts anything a DataStore can store, including `nil`. Nothing about its shape is checked.

### Containers

| Builder | Type | Default | Options |
|---|---|---|---|
| `Strata.optional(schema)` | `T?` | `nil` | |
| `Strata.array(schema, opts?)` | `{ T }` | `{}` | `minItems`, `maxItems`, `default`, `validate` |
| `Strata.map(key, value, opts?)` | `{ [K]: V }` | `{}` | `maxEntries`, `default`, `validate` |
| `Strata.tuple({ schemas })` | `{ A \| B }` | each item's default | |
| `Strata.struct(fields, opts?)` | `{ field: T, ... }` | each field's default | `extra`, `validate` |
| `Strata.tagged({ [tag] = { [name] = struct } }, opts?)` | a union of the variants, each with `tag: "name"` | the first variant by name | `default` (a variant name) |
| `Strata.fallback(schema)` | `T` | the schema's | |

- `array` needs keys `1..n` with no gaps.
- `map` keys must be a string, string literal or string enum schema.
- `tuple` needs exactly as many items as schemas, and its items can't default to `nil`. `reconcile` fills in missing trailing items.
- `struct` `extra`: `"keep"` (default) allows undeclared fields that can be stored, `"strip"` allows them too but removes them in `reconcile`, and `"reject"` fails the check.
- `tagged` variants must be structs that don't declare the tag field: Strata adds it. Each keeps its own struct options.
- `fallback` makes `reconcile` replace an invalid value with the default.

### Codecs

| Builder | Type | Stored as | Default |
|---|---|---|---|
| `Strata.vector3(opts?)` | `Vector3` | `{ x, y, z }` | `Vector3.zero` |
| `Strata.vector2(opts?)` | `Vector2` | `{ x, y }` | `Vector2.zero` |
| `Strata.color3(opts?)` | `Color3` | `{ r, g, b }` | black |
| `Strata.udim2(opts?)` | `UDim2` | `{ xScale, xOffset, yScale, yOffset }` | `UDim2.new(0, 0, 0, 0)` |
| `Strata.cframe(opts?)` | `CFrame` | 12 components | `CFrame.identity` |
| `Strata.codec(definition)` | your type | `definition.stored` | `definition.default`, or `decode(stored:default())` |

Options for the built-in codecs: `default`, `validate`. A `CodecDefinition<T>` has:

| Field | Type | |
|---|---|---|
| `name` | `string` | Used in errors: `expected Point, got table` |
| `stored` | `Schema<any>` | The stored form. Can't contain a codec |
| `is` | `(value: unknown) -> boolean` | Whether a value is of the type |
| `encode` | `(value: T) -> any` | Value to stored form |
| `decode` | `(stored: any) -> T` | Stored form, already checked against `stored`, to value |
| `default` | `T?` | A table default is rebuilt on every call |
| `validate` | `Validator<T>?` | |

### Validators

`validate` is `(value: T) -> (boolean, string?)`. It runs after the built-in checks. Return `false` and a reason to reject. If it errors, the value fails with the error message.

## Versioned data

### `Strata.versioned(config)`

| Field | Type | Default | |
|---|---|---|---|
| `schema` | struct schema | required | The current shape |
| `version` | `number` | required | The current version, an integer from 1 |
| `migrations` | `{ [number]: (data) -> table? }` | `{}` | `migrations[n]` upgrades version `n` to `n + 1` |
| `firstVersion` | `number` | `1` | The oldest version still accepted |
| `unversionedAs` | `number?` | `nil` | Treat data with no version as this version |
| `versionKey` | `string` | `"_version"` | Where the version is stored |
| `maxSize` | `number` | `4_194_304` | The most bytes the saved data may take |

Bad config is an error when `versioned` runs, including a missing or out-of-range migration.

### Methods

| Method | Returns | |
|---|---|---|
| `PlayerData:load(raw)` | `T?, LoadError?` | Upgrades, decodes, reconciles and checks a copy of `raw`. Never changes `raw` |
| `PlayerData:new()` | `T` | Fresh default data, stamped with the current version |
| `PlayerData:check(data)` | `boolean, string?` | Before saving: the current version, a valid shape and a size within `maxSize` |
| `PlayerData:checkAll(data)` | `{ string }` | Every problem `check` would find |
| `PlayerData:encode(data)` | `table` | A new table to save: codecs encoded, version stamped |
| `PlayerData:size(data)` | `number` | An estimate of the saved size in bytes |
| `PlayerData:assertLoads(raw, expected?)` | `T` | For tests: errors with the `LoadError`, or with the first field that differs from `expected` |
| `PlayerData.Type` | | Type-only: `typeof(PlayerData.Type)` |
| `PlayerData.schema`, `.version`, `.versionKey`, `.maxSize` | | The config, resolved |

### `LoadError`

| Field | Type | |
|---|---|---|
| `code` | `LoadErrorCode` | See below |
| `message` | `string` | What went wrong, with the path for `InvalidData` |
| `version` | `number?` | The version the data was saved at, when known |
| `errors` | `{ string }?` | For `InvalidData`: every error. The first is `message` |

| `code` | Meaning |
|---|---|
| `NotATable` | The saved value isn't a table |
| `MissingVersion` | No version, and `unversionedAs` isn't set |
| `BadVersion` | The version isn't an integer, or is older than `firstVersion` |
| `NewerVersion` | Saved by a newer version of your game. Don't save over it |
| `MigrationFailed` | A migration errored (the message has the traceback) or returned something other than a table |
| `InvalidData` | The data doesn't fit the schema, or can't be copied (it has a cycle) |

## Utilities

| | |
|---|---|
| `Strata.size(value)` | An estimate, in bytes, of a storable value saved as JSON. Errs on the large side |
| `Strata.DATASTORE_LIMIT` | `4194304`, the most a DataStore key holds |
| `Strata.isSchema(value)` | Whether `value` is a Strata schema |
| `Strata.VERSION` | Strata's version, such as `"0.2.1"` |

## Types

`Strata.Schema<T>`, `Validator<T>`, `NumberOptions`, `StringOptions`, `BooleanOptions`, `EnumOptions<T>`, `ArrayOptions<T>`, `MapOptions<K, V>`, `StructOptions`, `TaggedOptions`, `CodecDefinition<T>`, `CodecOptions<T>`, `VersionedConfig<S>`, `Versioned<T>`, `Migration`, `LoadError` and `LoadErrorCode` are exported from the module.
