---
sidebar_position: 4
---

# FAQ and troubleshooting

## My types are `unknown`

Strata infers types with type functions, which only Luau's **new type solver** supports. Turn it on in Studio if it isn't already your default, and in luau-lsp with `--flag:LuauSolverV2=true`. At runtime, Strata works with either solver.

## A player's load fails with `NewerVersion`

A newer server saved their data during a rolling update, and this server is older. Don't save. Kick the player with a "please rejoin" message: they'll land on a new server. Nothing is lost, because `load` never changed the save.

## A load fails with `InvalidData`

The saved data doesn't fit the schema even after migrating. `err.message` names the first bad field and `err.errors` lists all of them. Usually one of these is the cause:

- The schema got stricter (a new `max`, a shorter `maxLength`) without a migration that brings old data into range.
- A migration missed a case: test it with real old saves and [`assertLoads`](guides/migrations.md#testing-migrations).
- A field is genuinely corrupt. If it isn't worth losing a player over, wrap it in `fallback`.

## `check` fails before a save, but the data loaded fine

Something changed the data after it loaded: a script set a field to the wrong type, put a `Vector3` in a plain field, or grew a list past its limit. The error names the path. `checkAll` lists everything at once.

## Why does `check` refuse my `Vector3`?

DataStores can't store it. Declare the field as `Strata.vector3()` and save `PlayerData:encode(data)`. See [Roblox types and codecs](guides/roblox-types.md).

## Why do map keys have to be strings?

DataStores save JSON, which only has string keys. A table with number keys would come back changed, or not save at all. To key by a number, use an array, or `tostring` the key.

## Why is the tag of a `tagged` union a key and not an argument?

`Strata.tagged({ kind = { ... } })` rather than `Strata.tagged("kind", { ... })`: Luau infers a string argument as plain `string`, which would make the tag type `kind: string` and break narrowing. As a table key, the tag keeps its exact name.

## Does Strata save data?

No. Strata never touches DataStores. It works on whatever table your saving code gives it, from ProfileStore, your own DataStore code, or anything else.

## How fast is it?

Fast enough to run on every load and save. A save with 200 pets, 300 items and 500 quests loads in under 2 ms. See [Performance](performance.md).
