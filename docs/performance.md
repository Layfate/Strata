---
sidebar_position: 5
---

# Performance

Strata runs once when a player joins (`load`) and once before each save (`check`, `encode`). Neither needs to be fast in a hot loop, but both should be cheap enough not to think about.

The benchmark in [`bench/run.luau`](https://github.com/Layfate/Strata/blob/main/bench/run.luau) times a large save: 200 pets, 300 tagged-union items and 500 quests, about 32 KB once saved. Measured with Lune 0.11 on a desktop PC:

| Operation | Time |
|---|---|
| `load` (migrate, reconcile, check) | 1.8 ms |
| `check` (including the size check) | 1.7 ms |
| `checkAll` | 1.7 ms |
| `encode` | 0.3 ms |
| `size` | 0.7 ms |

Your numbers will differ with your machine and your schema. Run `lune run bench/run` to measure your own.

- **Errors stop early.** `check` returns at the first error. Only `checkAll`, and `load` when it fails, go on to collect every error.
- **No codecs, no conversion.** A schema without codecs skips encoding and decoding entirely; `encode` is a plain copy.
- **Schemas are built once.** All the option checking happens when the schema is defined. Checking a value does no setup.
