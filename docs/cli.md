# Running benchmarks

Run the commands below from the checkout root after the [quickstart](../README.md#quickstart).

To run the full example suite, build the [HTTP fixture](http.md#local-http-fixture) first:

```sh
blood build web_server.main --release -o out/web_server
./out/deltick
```

| Invocation | What it does |
|---|---|
| `deltick --help` | Show usage without registering or executing cases. |
| `deltick check` | Validate registrations and list IDs without launching workloads, setting up fixtures or sending requests. |
| `deltick [options]` | Execute the compiled suite. Use `--filter math/simple` for the pure microbenchmark. |
| `deltick compare --base A --head B` | Require two targets and alternate their order. The same flags also work directly on the default invocation. |

`--filter` selects a case-sensitive substring of an ID. An empty selection is an error. `--json` prints the selected IDs for `check` or one report for execution, including failed measurements. Diagnostics go to stderr. Exit codes: `0` success, `1` failed or cancelled run, incompatible evidence or failed gate, `2` invalid arguments, unreadable/malformed files or infrastructure error. Performance gates are opt-in.

## Comparisons and run policy

For native comparisons, compile the same suite against each revision. For example, with two builds in `out/`:

```sh
./out/deltick compare --filter sum/ --base ./out/base --head ./out/head --json
```

Use distinct target strings and select one target type with `--filter`. A command or managed service target replaces the executable only. External HTTP targets replace the authority (`host:port`), preserving the path and query. Native targets are suite executables; the harness rejects missing cases, mismatched input fingerprints or different batch counts. Build with comparable flags. Record revision IDs and workload build settings with `--base-rev`, `--head-rev` and `--build`; these are user-supplied labels.

Set these fields on `s` in `define`. The CLI can override the first three with `--warmup`, `--repeats` and `--timeout-ms`:

| Field | Default | Meaning |
|---|---:|---|
| `warmup` | 1 | Unscored invocations per side, 0–100 |
| `repeats` | 6 | Measured rounds, 1–1000; even for a comparison |
| `timeout_ms` | 5000 | Per-sample budget, 1–3600000 ms, plus cleanup |
| `target_batch_ns` | 0 | Target duration for simple `bench` batches, 0–1000000000 ns; zero disables calibration |
| `conditions` | empty | Public reproduction notes |

With calibration enabled, the first warmup uses 128 operations per side. The runner scales the count once from the slower side's duration, rounding up and clamping to 128–65536. All later batches use that same count on both sides. A failed pilot leaves the count at 128 and fails the run. `--warmup 0` skips calibration. The target is approximate: a short pilot can be noisy, and memory for stored results grows with the batch. Fixture, command and HTTP counts never change. The report records `target_batch_ns`, the measured `operations_per_sample` and the actual `sample.operations` for each warmup.

Cases run serially. Each comparison round runs both sides, alternating base/head then head/base (`schedule: "ABBA"`). The measured order restarts after warmup. A failed side excludes its whole pair; a failed warmup also fails the run. Raw observations retain order, side, round, warmup and inclusion flags. To measure a first invocation, use zero warmups and one single-version repeat. Each command, managed server and native worker gets a fresh process. Warmups may prime shared caches. Disk caches and external state are left alone.

See [reports and CI](reports.md) for saved baselines and regression gates.

## Verification

With the example CLI and HTTP fixture built, run:

```sh
blood check
blood lint
blood test --engine native --dev
blood test --engine native --release
blood build probe.main --release -o out/probe
sh tests/e2e.sh
```

The integration script uses a POSIX shell and `jq` for test assertions, and Blood for a negative compilation test. It exercises the [second suite](../tests/suite/main.blood), timeouts, group cleanup, cancellation, stale fixtures, invalid pairs, JSON reports and loopback HTTP on ports 18080–18082. Run one integration script at a time. See [the runner tests](../lib/src/runner_tests.blood) for using `deltick.Suite` and `deltick.run` directly from Blood.

[Back to Deltick](../README.md)
