# Deltick

Benchmark native functions, commands and HTTP services in a typed Blood suite that compiles into a standalone CLI.

```blood
namespace cli

priv fn define(mut s: deltick.Suite) {
    s.describe("math") { b =>
        b.bench("isqrt") { std.u64.black_box(42u64).isqrt() }
    }
}

pub fn main() -> u8 {
    provide { std.sys.Host, std.sys.ProcSys, std.os.Libc, deltick.UsageSys } {
        deltick.cli(define)
    }
}
```

## Quickstart

On macOS arm64, the [latest release](https://github.com/tobiasfoerg/deltick/releases/latest) includes a prebuilt example CLI, the MIT license and a separate SHA-256 checksum file. You can run the native examples without Blood. Build from source for Linux or the HTTP fixture.

On Linux, use v0.1.1 or later. [v0.1.0](https://github.com/tobiasfoerg/deltick/releases/tag/v0.1.0) referenced a macOS-only listener API during compilation.

To build the [example suite](examples/suite/main.blood), install [Blood 0.0.30](https://github.com/anomalyco/blood/releases/tag/v0.0.30) and its native build prerequisites:

```sh
git clone https://github.com/tobiasfoerg/deltick.git
cd deltick
mkdir -p out
blood build cli.main --release -o out/deltick
./out/deltick check
./out/deltick --filter math/sum/32
```

`check` lists cases without running them. To try the smaller suite above, replace `examples/suite/main.blood` with the snippet, rebuild and run `./out/deltick --filter math/isqrt`.

## Compare two builds

With the same suite compiled at two revisions as `out/base` and `out/head`, alternate their run order and save the measurements:

```sh
./out/deltick compare --filter math/sum/32 --base ./out/base --head ./out/head --json > out/pair.json
./out/deltick render out/pair.json --markdown > out/pair.md
```

`render` also supports `--junit`. It reads the saved report without rerunning the benchmark.

## Guides

- [Write a suite](docs/suites.md) · [Migrate from blood-bench](docs/suites.md#migrating-from-blood-bench)
- [CLI and run policy](docs/cli.md) · [Commands and HTTP services](docs/http.md)
- [Baselines, regression gates and CI reports](docs/reports.md) · [Coverage and limits](docs/benchmark-coverage.md)

## Contributing

Read [Contributing](CONTRIBUTING.md) before changing the repository. Fresh
clones can install the optional Vite+ `pre-commit` and `commit-msg` hooks with
`pnpm install --frozen-lockfile`. Pre-commit runs `vp staged` on staged JS/TS
and JSON files, preserving partial staging and unrelated edits; commit-msg
runs commitlint with the same shared rules as CI. `vite.config.ts` sets
`fmt.singleQuote` to `false`; run `vp fmt --check`, `vp lint` and `vp test run`
(full checks also run in CI). Use Conventional Commits for commits, PR titles
and final squash titles, for example `fix(runner): retain timeout` and
`chore(release): v0.2.0`. Normal Blood builds and Deltick users do not need
Node, pnpm or JavaScript dependencies. Existing Git hooks are preserved when
the Vite+ dispatcher is installed.

[MIT license](LICENSE) · Copyright © 2027 Tobias Foerg
