# Contributing to Strata

Thanks for helping. Bug reports, ideas and pull requests are all welcome.

## Reporting a bug

[Open an issue](https://github.com/Layfate/Strata/issues/new/choose) with the smallest schema and value that show the problem, what you expected, and what happened. A failing `check` message or `LoadError` is the most useful thing you can paste.

## Proposing a change

For anything bigger than a fix, open an issue first so we can agree on the shape before you write it. Strata keeps a small API on purpose. A new feature should solve a problem many games have with player data, and fit how the existing builders work.

## Working on the code

Install the toolchain with [Rokit](https://github.com/rojo-rbx/rokit) (`rokit install`), then run what CI runs:

```sh
lune run tests/run                         # tests (also: luau tests/run.luau)
stylua --check src tests examples bench    # format
selene src tests examples bench            # lint
scripts/check-types.sh globalTypes.d.luau  # types, with the new solver
lune run bench/run                         # benchmark, when touching hot paths
```

`check-types.sh` needs the Roblox type definitions from [luau-lsp](https://github.com/JohnnyMorganz/luau-lsp/blob/main/scripts/globalTypes.d.luau).

What a pull request needs:

- **Tests.** A fix comes with a test that failed before it. A new builder gets unit tests in `tests/`, an entry in the schema list in `tests/Fuzz.spec.luau`, and, if it changes types, a file in `tests/types/pass` (and one in `tests/types/fail` if a mistake should be a type error).
- **Docs.** Update the README and the page under `docs/` that covers the change, and add a line under `## [Unreleased]` in `CHANGELOG.md`.
- **No new dependencies.** Strata is plain Luau and runs in Roblox, Lune and the Luau CLI.

## Design rules

These are why Strata behaves the way it does, so changes should keep them:

1. **A check reports, it never throws.** `check`, `checkAll` and `load` return errors. Only `assert`, `assertLoads` and bad schema definitions throw.
2. **Mistakes fail when the server starts.** Bad options, invalid defaults and gaps in the migration chain error when the schema is defined.
3. **`load` never changes its input.** A failed load leaves the save exactly as it was, so saving nothing keeps it safe.
4. **Errors name the path.** Every message starts with where the problem is: `pets[2].level: ...`.

## Code of conduct

Be kind and assume good faith. This project follows the [Contributor Covenant 2.1](https://www.contributor-covenant.org/version/2/1/code_of_conduct/).
