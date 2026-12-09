# Project Agents.md Guide

This is a [MoonBit](https://docs.moonbitlang.com) project (`ihb2032/tervyx`) — a
modular high-performance core extension library inspired by battle-tested
systems libraries (Abseil, Folly, Rust crates, Caffeine, Agrona, Jane Street
`Core`).

You can browse and install extra skills here:
<https://github.com/moonbitlang/skills>

## Project Structure

- MoonBit packages are organized per directory; each directory contains a
  `moon.pkg` file listing its dependencies. Each package has its source files,
  blackbox test files (ending in `_test.mbt`), whitebox test files (ending in
  `_wbtest.mbt`), and benchmark files (ending in `_bench_test.mbt` or using
  `test` / `@bench.T`).
- In the toplevel directory, `moon.mod` lists module metadata, supported
  backends (`wasm`, `wasm-gc`, `js`, `native`), and the strict warning profile.
- Prefer independent, cohesive sub-packages with minimal cross-dependencies so
  downstream users pay only for the containers and utilities they import.

## Coding Convention

- MoonBit code is organized in block style, each block separated by `///|`, so
  the order of blocks is irrelevant and refactors can operate block by block.
- Keep deprecated blocks in a file called `deprecated.mbt` in each <!-- doc-guard: unresolved -->
  directory.
- Keep public containers and helpers mechanically sympathetic: prefer flat
  `FixedArray` storage, `#valtype` value structs, `V128` SIMD with scalar
  fallback parity, and zero/low-allocation APIs where appropriate.
- Do not retain caller-owned mutable containers (`Array`, `Map`, etc.) across a
  public API boundary without an explicit visible copy (enforced by
  `check_array_copy_boundaries.py`).

## Tooling

- `moon check --deny-warn` enforces zero compiler warnings under the strict
  warning profile configured in `moon.mod`.
- `moon fmt` formats code; CI runs `moon fmt --check`.
- `moon ide` provides project navigation helpers (`peek-def`, `outline`,
  `find-references`).
- `moon doc` generates the HTML API reference from docstrings into `_build/doc`
  (`--serve` for a local preview). `docs.yml` deploys `_build/doc` to GitHub
  Pages on every push to `main`. Per-symbol behavior belongs in docstrings so
  mooncakes.io and GitHub Pages stay in sync automatically. The Windows local
  `moon doc` run is not trustworthy; the Linux deploy workflow is authoritative.
- `moon info` regenerates `pkg.generated.mbti` interface files. If nothing in
  `.mbti` changes, the external API surface did not change. CI checks both
  tracked interface drift and untracked newly generated `.mbti` files.
- Before finishing any change, run `moon info && moon fmt`, inspect `.mbti`
  diffs, and verify `moon check --deny-warn`.
- Run `moon test` (and `moon test --target all` for cross-backend parity across
  `wasm`, `wasm-gc`, `js`, and `native`). Prefer `assert_eq` or
  `assert_true(pattern is Pattern(...))` for deterministic algorithms and
  data-structure contracts; use `debug_inspect` with `derive(Debug)` for
  structured snapshots rather than `Show`.
- Run `moon prove` (on Linux / WSL2 with Z3 `4.12.6`) to verify the Why3/Z3
  proof obligations colocated directly in each owning package (`memscan`,
  `small_vec`, `slot_map`, `flat_map`, `btree`, `ring`, `cache`, `index_map`,
  `heap`, `filter`, and `intern`, each with `proof_enabled = true` and
  `proof.mbtp`). CI enforces `moon prove` on `ubuntu-latest`.
- Run `moon bench --target all --release` to execute benchmarks across `wasm`,
  `wasm-gc`, `js`, and `native` and confirm they stay runnable without runtime
  errors. Every public sub-package must ship `*_bench_test.mbt` comparing
  against `moonbitlang/core` or scalar baselines and record cross-backend
  design and benchmark results in `docs/packages/<pkg>.md`.

## One Fact, One Home

Every documentation drift starts when a fact is written in two places and only
updated in one. Give each fact a single authoritative home and link to it from
elsewhere:

| Fact | Home |
| --- | --- |
| A rule CI enforces | the workflow or guard script that enforces it |
| What a symbol does, its signature, and complexity/contract | its docstring + `pkg.generated.mbti` (rendered by `moon doc` and mooncakes.io) |
| Unified cross-package container & scanner API rules | `docs/api_conventions.md` (category rules only — do not duplicate exhaustive per-package method lists) |
| Per-package design tradeoffs, formal proof inventory/counts, and 4-backend benchmarks | `docs/packages/<pkg>.md` (single home — do not duplicate per-function proof lists or benchmark tables in `README.md` or `docs/README.md`) |
| Package catalog & cross-language atlas | `README.md` and `docs/README.md` (high-level links only) |
| Module version and supported backends | `moon.mod` |
| Toolchain version pin | `.github/workflows/ci.yml` and `.github/workflows/docs.yml` (kept in sync by `open_update_prs.sh`) |
| What each guard governs and how to run it | this file |

## Quality Guards

CI runs automated guards alongside compiler checks and tests. On Windows, run
shell guards from Git Bash or WSL:

```sh
python -B .github/scripts/check_array_copy_boundaries_test.py
python -B .github/scripts/check_array_copy_boundaries.py
sh .github/scripts/check_enum_surface.sh
sh .github/scripts/check_comment_references.sh
```

- **Array ownership guard** (`check_array_copy_boundaries.py`): rejects public
  functions that retain a caller-owned `Array[...]` parameter in a field,
  constructor payload, assignment, or callee without a visible `.copy()`. Its
  unit tests (`check_array_copy_boundaries_test.py`) run first so the scanner
  cannot silently stop catching shapes.
- **Enum surface lock** (`check_enum_surface.sh`): pins the exact variant set of
  every public `pub(all)` enum / suberror in
  `.github/scripts/enum_surface.snapshot`, and blocks mutable-container payloads
  unless explicitly justified in `.github/scripts/enum_array_payloads.allowlist`.
  After an intentional public enum change, regenerate with
  `sh .github/scripts/check_enum_surface.sh --write`.
- **Comment references guard** (`check_comment_references.sh`): verifies that
  `@pkg.Name`, `Type::method`, and file references in tracked Markdown and
  source comments resolve against real declarations and files, and prevents
  source comments from hardcoding internal `.mbt` navigation paths. Lines that
  deliberately reference removed or schematic names carry
  `doc-guard: historical` or `doc-guard: unresolved`.
- **Absolute wording advisory** (`review_absolute_wording.sh`): advisory-only
  check on PRs that flags absolute prose claims ("all", "every", "never",
  "always", "total", "only", "full surface") for human verification.

## Git Hooks

Enable the repository pre-commit hook locally:

```sh
git config core.hooksPath .githooks
```

The hook runs the fast local gate (`moon check --deny-warn`, `moon fmt`,
`moon info` drift check including untracked `.mbti` files, and `moon test`).

## Completion Requirements

- Keep line coverage at 100%. Before finishing a change, run
  `moon coverage analyze` and require it to report
  `All source files are fully covered`.
- Ensure `moon check --deny-warn`, `moon fmt --check`, `moon info` (clean diff),
  `moon prove`, `moon test --target all`, `moon bench`, and the guard scripts
  all pass.
- Update user-facing documentation and design/plan documents whenever behavior
  or public APIs change.
- Each commit must contain only files changed for the current task. Stage files
  explicitly; never include unrelated or pre-existing working-tree changes.
