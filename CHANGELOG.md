# Changelog

All notable changes to Strata are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and Strata uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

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
