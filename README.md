# blood-bench

Benchmark commands, HTTP services and typed Blood functions. Define a workload once, run it against one build or supply two targets for a paired comparison. See the [original scope](SCOPE.md) for design goals.

## Quickstart

Use **Blood 0.0.30** with its native build prerequisites. The CLI has no script runtime or external package dependencies. Workloads can use their own languages and runtimes. Run these commands from the repository root:

```sh
mkdir -p out
blood build cli.main --release -o out/bench
blood build example.main --release -o out/sums
blood build web_server.main --release -o out/web_server
./out/bench check examples/command.json
./out/bench run examples/command.json
./out/bench run examples/http.json
./out/bench run examples/native.json --json > out/native-report.json
```

`check` validates the plan without launching a process or sending requests. `run` performs validation again and checks actual results. Exit codes: `0` success, `1` failed or cancelled run, `2` invalid input or infrastructure error. A statistically inconclusive result or slowdown does not fail CI. `--json` writes one report to stdout, including for failed measurements. Plan errors go to stderr.

## Plans and comparisons

The [command plan](examples/command.json) runs `/bin/echo` with an argument and checks exact stdout including its newline. `argv` goes directly to the OS. Use trusted plans only: they can execute arbitrary programs with your permissions. Commands default to exit `status` 0. Omit `stdout` to check only status. Stdin and stderr go to the null device. Stdout has a 16 MiB limit and uses Blood's lossy UTF-8 decoding. Elapsed time spans launch, stdout capture and observed child exit. Validation, group cleanup and reaping occur afterwards.

For comparison, supply two builds of the same workload. This example compares two paths to the same executable as a smoke test:

```sh
./out/bench run examples/compare.json --base /bin/echo
./out/bench run examples/compare.json --base /bin/echo --head /bin/../bin/echo
```

`{target}` in `argv[0]` selects the program. Other arguments, expected results, IDs, fixtures and measurement policy stay fixed. For an external HTTP service use `http://{target}/path` and pass `host:port` targets. Supply **distinct** target strings for paired runs. The tool does not check out revisions or build them. Build both with comparable compiler flags. Record revision IDs and workload build settings with `--base-rev`, `--head-rev` and `--build`; these are user-supplied labels. Keep the plan and artifacts with the report; use non-sensitive target names.

Each plan contains `cases` with unique `id` and `kind`. Optional plan fields:

| Field | Default | Meaning |
|---|---:|---|
| `warmup` | 1 | Unscored invocations per side, 0–100 |
| `repeats` | 6 | Measured rounds, 1–1000; even for a comparison |
| `timeout_ms` | 5000 | Per-sample budget, 1–3600000 ms, plus cleanup |
| `conditions` | empty | Public reproduction notes |

Cases run serially. Each comparison round runs both sides, alternating base/head then head/base. The measured order restarts after warmup. A failed side excludes its whole pair; a failed warmup also fails the run. Raw observations retain order, side, round, warmup and inclusion flags. To measure a first invocation, use zero warmups and one single-version repeat. Each command, managed server and native worker gets a fresh process. Warmups may prime shared caches; no disk cache flushing, CPU pinning or external state reset is performed.

## HTTP services

[The HTTP plan](examples/http.json) runs a local fixture on `127.0.0.1:18080`. Change both the port argument and URL if needed. With `argv`, the runner checks the local address is available, launches a foreground server, waits for readiness, runs the load and stops its own process group. The bind check and child liveness checks reduce accidental attribution; they cannot prove who owns a socket if another process races startup. Omit `argv` for an existing server. External services are never stopped.

The client uses HTTP/1.1 GET with a fresh connection per request. Use `localhost` or a numeric IP. No DNS, TLS, redirects, compression or keep-alive. The readiness path defaults to `/` and must return 200–399. Managed `startup_ns` measures launch to readiness. The timeout covers readiness and load together. Each load request must match both `status` and the exact UTF-8 `body`. Responses are limited to 16 MiB including headers (64 KiB header limit). Use dedicated endpoints and small responses.

`concurrency` sets 1–128 simultaneous connections (default 1). `requests` defaults to 100 and must be at least concurrency and at most 100000. The client counts only validated responses toward `correct_per_second`. Any error invalidates the sample. Unissued requests at timeout count as errors. Raw latencies include issued failures and span connection setup through validation. Per-sample p50, p95 and p99 use nearest rank. Fewer than 100 observations give little evidence for p99.

## Typed native suites

The [example package](examples/native/main.blood) dispatches stable IDs to ordinary typed cases. Add a workspace member depending on `bench` as in [its manifest](examples/native/package.blood). Define setup, operation, validation and teardown functions, then pass the dispatcher to `bench.worker` from `main`. The core call is:

```blood
bench.measure(c, batch, setup, sum, check, release)
```

`setup(c)` produces a fresh owned fixture per operation. The timed loop passes each fixture by mutable borrow to `sum`, storing each result in a preallocated vector. After timing, the harness hashes results, checks every result against its case and fixture, and runs teardown. Validation returns an empty string on success or a public diagnostic. Index and checksum barriers discourage optimization; avoid constant operations and compare multiple batch sizes. The time includes loop, barrier and result-storage overhead. Memory scales with the batch. See [the generic signature](lib/src/native.blood) for bounds and callback modes.

[The native plan](examples/native.json) names the worker executable, case ID, `batch` (1–1000000) and `fixture` version. Each worker receives the ID and batch size and reserves stdout for its reply. The harness rejects a different fixture version, ID or operation count. Change fixture versions when inputs or validation change. Identity is declared by the suite; the harness cannot prove the contents match. For paired builds use `"argv":["{target}"]` and pass the two compiled workers. Worker launch and setup count against the timeout and stay outside the timed batch.

## Reading the report

`results[].observations[].sample.ns` is total wall time in nanoseconds for the measured work. `base_ns` and `head_ns` summarize valid **whole samples**. Divide their medians by `operations_per_sample` for ns/op. For HTTP this is elapsed time per successful request across all workers, distinct from individual request latency. The human report shows relative median absolute deviation and flags sparse or noisy series.

`comparison` uses Blood's `std.perf.stats.analyze_ns` defaults: median paired base/head duration ratio, bootstrap 95% interval, at least six valid pairs and a 2% practical threshold. Above 1 favors head. Inspect the interval, reason and raw samples before drawing conclusions. A confidence interval cannot correct systematic bias.

Reports include OS, architecture, CPU count, timestamp, tool/compiler versions, targets, conditions and a non-cryptographic plan fingerprint. They omit argv, expected bodies and captured output. IDs, target strings, fixture labels, conditions and validator diagnostics are public report data. Reports are buffered in memory; choose request and repeat counts accordingly.

## Resource and lifecycle limits

- `cpu_us` is user plus system CPU in microseconds. `peak_bytes` is peak resident memory. Commands, native workers and managed servers use `wait4` for the direct child over its lifetime, including startup and teardown. The OS may include children it waited for. This is not a process-tree total. External server metrics are unavailable.
- HTTP `client_cpu_us` is process CPU consumed during load. `client_peak_bytes` is the runner's lifetime high-water mark, including prior samples. `client_cpu_busy` flags CPU time at least 90% of load wall time; check whether the single-threaded client is limiting throughput. Run the library in a dedicated process.
- Native `heap_allocs` and `heap_bytes` use `std.perf.Span` counters for the timed thread and whole batch. These are cumulative Blood heap allocations, not live memory. `null` means unavailable. CPU and RSS use `-1` for unavailable measurements.
- The runner monitors INT, TERM and HUP between samples. Cancellation waits for the current sample to finish or time out, then stops scheduling. Owned process groups are forcibly cleaned up. A process that creates a new session or leaves the group can escape. An uncatchable kill or a harness crash can interrupt cleanup. Use foreground servers and isolated test data.
- Target: 64-bit macOS and Linux. Verified on Apple Silicon macOS; Linux remains unverified. The library uses Blood's standard POSIX services and a `getrusage` binding for the 64-bit Darwin/Linux ABI. No Windows support.

## Verification

After building the three binaries above:

```sh
blood check
blood lint
blood test --engine native --dev
blood test --engine native --release
sh tests/e2e.sh
```

The integration script uses a POSIX shell and `jq` for test assertions. It exercises timeouts, group cleanup, cancellation, stale fixtures, invalid pairs, JSON reports and loopback HTTP. See [the runner tests](lib/src/runner_tests.blood) for using `bench.Plan` and `bench.run` directly from Blood.
