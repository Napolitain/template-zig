# template-zig

See [AGENTS.md](AGENTS.md) for the working, verification, performance and commit policies.
Project records: [decisions](docs/decisions.md), [architecture](docs/architecture.html) and
[security](docs/security.html). GitHub shows the HTML pages as source; open them from a checkout.

Minimal Zig template, hooks via [prek](https://prek.j178.dev).

```
src/root.zig    library module
src/main.zig    executable
tests/          property and fuzz tests of the public API
tools/          build helpers (coverage, fuzz and mutation gates)
```

```sh
prek install                         # install pre-commit + pre-push hooks
zig build run
zig build test                       # unit, property and fuzz (corpus only) tests
zig build check                      # compile everything without running it
zig build -Doptimize=fast            # stripped, full LTO (no LTO on macOS)
zig build coverage                   # kcov → zig-out/coverage/index.html, fails below 80%
zig build fuzz                       # bounded fuzzing (see below)
zig build mutation                   # mutation testing (see below)
prek run -a                          # pre-commit hooks
prek run -a --hook-stage pre-push    # pre-push hooks
```

- pre-commit: `zig fmt`, `zig build`
- pre-push: `zig build test coverage` (tests + coverage gate)
- manual and weekly in CI (`.github/workflows/mutation.yml`): `zig build mutation`, `zig build fuzz`

Opinionated defaults: native CPU target, release builds are stripped and use full LTO, except on macOS: Zig's LTO needs LLD, which cannot link Mach-O.

Requires Zig 0.17.1 or later (`minimum_zig_version` in `build.zig.zon`). Zig 0.17 renamed the optimize modes to `debug`, `safe`, `fast` and `small`.

## Optional Nix shell

Installing the tools directly on NixOS (or another OS) remains supported. The
optional shell supports x86_64/aarch64 Linux and Apple Silicon macOS. With Nix
flakes enabled:

```sh
nix develop --command "$SHELL"       # keep your shell, aliases and prompt
# Or: nix develop                   # use Nix's default Bash shell
```

Then run the normal development commands in this README. Each template has its own
`flake.nix` and `flake.lock`, using `github:NixOS/nixpkgs/nixpkgs-unstable`.
To refresh to the latest unstable packages, run `nix flake update nixpkgs`,
then leave and re-enter the shell. Commit the updated lock file with your project.

The shell supplies Zig and, on Linux, kcov for coverage. The coverage command
requires Linux; building and running tests also work on macOS.

## Coverage

[kcov](https://github.com/SimonKagstrom/kcov) (`nix shell nixpkgs#kcov`, `apt install kcov`) runs on pre-push and in CI. Coverage of `src/` (library tests) fails below 80% lines; override with `zig build coverage -Dcoverage-min=90`. The check is `tools/coverage_check.zig`, reading kcov's `coverage.json`.

## Property-based testing

[Minish](https://github.com/CogitatorTech/minish) generates inputs and shrinks failures to a minimal case; see `tests/greet.zig`. It runs with `zig build test` and is linked only into that test binary.

```zig
fn sortIsIdempotent(xs: []const i32) !void { ... }

test sortIsIdempotent {
    const lists = minish.gen.list(i32, minish.gen.int(i32), 0, 50);
    try minish.check(std.testing.allocator, lists, sortIsIdempotent, .{});
}
```

Replay a failure by passing the printed seed: `.{ .seed = ... }`. Minish reports success on stderr, so Zig prints `OK. 100 tests passed.` followed by a `failed command:` line even when the tests pass; trust the exit code.

## Fuzzing

Zig's built-in coverage-guided fuzzer (`std.testing.fuzz`); see `fuzzGreet` in `tests/greet.zig`. `zig build test` only replays the listed corpus.

```sh
zig build fuzz                       # 100K inputs per fuzz test, fails on a crash
zig build fuzz -Dfuzz-limit=1M
zig build test --fuzz                # until stopped, with a web UI
```

A failing input is saved to `.zig-cache/f/crash`. Copy it into `tests/` and add `@embedFile("<file>")` to the test's `.corpus` so that `zig build test` always replays it. `zig build test --fuzz=<limit>` exits 0 even after a crash (Zig 0.17.1), so use `zig build fuzz` in scripts.

## Mutation testing

No maintained Zig mutation tool was found, so `tools/mutation.zig` is a small one. It changes `src/` one place at a time in a copy under `.zig-cache/mutation`, and fails if `zig build test` still passes:

```sh
prek run --hook-stage manual zig-mutation --all-files
```

It swaps comparison, arithmetic and boolean operators, alters strings, empties `void` functions and makes `bool` functions constant. It skips `src/main.zig`, `test` blocks and lines containing `mutation: skip` (for mutants that do not change behavior). Mutants that do not compile are counted as unviable, not killed. Every mutant is a rebuild, so run time grows with `src/`.

## Profile-guided optimization

No supported PGO workflow is exposed for Zig sources by this template's Zig 0.17
CLI/build API. Instrumentation generate/use, sampling/AutoFDO and Propeller-style
layout/relinking are therefore not supplied. `zig build-exe --help` exposes LLVM
backend and LTO switches, but that does not imply profile generation or consumption.
Clang flags accepted by `zig cc` for C/C++ do not enable PGO for `src/*.zig`.

Continue using `zig build -Doptimize=fast`. Measure realistic workloads
with repeated runs before changing optimization settings. kcov measures test
coverage; its output is not an optimization profile. Reassess support when changing
Zig versions against the [Zig source and build API](https://github.com/ziglang/zig).
