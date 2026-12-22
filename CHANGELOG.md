# Changelog

All notable changes to Strata are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and Strata uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.2.1] - 2026-12-22

### Added

- Documentation under `docs/`: getting started, guides (modeling data, migrations, Roblox types, ProfileStore), a full API reference, an FAQ and performance numbers. pesde shows it on the package page.
- Property tests that run thousands of random and corrupted values through every kind of schema and through `load`.
- A benchmark, `bench/run.luau`, and contribution guidelines.

### Changed

- `Strata.size`, and so `PlayerData:check`, is about twice as fast: strings that need no escaping are measured in one scan.

### Fixed

- `Strata.size` counted `-0` as 2 bytes, but JSON encoders write it as `-0.0`. It now never undercounts it.
- An `InvalidData` error for saved data that can't be copied (it contains a cycle) now has `err.errors`, like every other `InvalidData` error.

## [0.2.0] - 2026-12-22

### Added

- `Strata.tagged`: one of several structs told apart by a tag field, such as inventory items. The inferred type is a union that narrows when you check the tag (`if item.kind == "sword"`).
- `Strata.tuple`: a fixed-length array whose items each have a schema.
- Roblox types: `Strata.vector3`, `vector2`, `color3`, `udim2` and `cframe`, stored as numbers. `Strata.codec` does the same for your own types.
- `schema:encode` and `schema:decode`, plus `PlayerData:encode`, for data that holds codecs. `load` now decodes after migrating.
- `Strata.size` and `PlayerData:size` estimate the saved size in bytes. `Strata.versioned` takes `maxSize` (defaulting to the DataStore limit, 4,194,304 bytes), and `PlayerData:check` fails for data bigger than that.
- `schema:checkAll` and `PlayerData:checkAll` return every error, not just the first. An `InvalidData` load error lists them all in `err.errors`.
- `PlayerData:assertLoads(raw, expected?)`, for testing migrations against real old saves.

### Fixed

- A struct with `extra = "strip"` didn't check its extra fields at all, so `PlayerData:check` passed data with an extra field that couldn't be stored (a function, a `Vector3`, NaN). Those fields are now checked like `"keep"` checks them, and `reconcile` still removes them.

## [0.1.1] - 2026-12-18

### Fixed

- `load` copies what each migration produces, so a migration that assigns a shared table (`data.settings = DEFAULT_SETTINGS`) no longer makes players share, and change, the same data.
- A `validate` function that errors now fails the check with its message. Before, the error escaped from `check` and `load`.
- Dictionary keys that aren't valid UTF-8 are refused, like string values already were.

## [0.1.0] - 2026-11-29

The first release.

- Schema builders: `number`, `integer`, `string`, `boolean`, `literal`, `enum`, `optional`, `array`, `map`, `struct`, `fallback` and `any`, each with `check`, `assert`, `default` and `reconcile`.
- The Luau type is inferred from the schema (`typeof(schema.Type)`), with Luau's new type solver.
- DataStore-aware validation: finite numbers, valid UTF-8, safe integers, no mixed tables, arrays without gaps, string keys and no cycles. Errors name the path to the bad value.
- `Strata.versioned`: ordered migrations checked at definition time, `load` that never changes its input and refuses data from a newer version, typed `LoadError` codes, and `check` before saving.
- ProfileStore example.
