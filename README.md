# Deltick

[![Deltick checks](https://github.com/tobiasfoerg/deltick/actions/workflows/checks.yml/badge.svg)](https://github.com/tobiasfoerg/deltick/actions/workflows/checks.yml)
[MIT License](LICENSE) · Copyright © 2027 Tobias Foerg

Benchmark commands, HTTP services and native functions. Write a typed suite in Blood and compile it into a standalone CLI. Deltick checks results, alternates paired runs and reports timing, latency and resource usage. Save a baseline or generate Markdown and JUnit from the same JSON report.

[Write a suite](#write-a-suite) · [Compare builds](#comparisons-and-run-policy) · [CI reports](#save-evidence-and-generate-ci-reports) · [Coverage and limits](docs/benchmark-coverage.md)

## Quickstart

Install [Blood 0.0.30](https://github.com/anomalyco/blood/releases/tag/v0.0.30) and its native build prerequisites. The example uses a POSIX shell and a local HTTP fixture. Build from source:

```sh
git clone https://github.com/tobiasfoerg/deltick.git
cd deltick
mkdir -p out
blood build cli.main --release -o out/deltick
blood build web_server.main --release -o out/web_server
./out/deltick check
./out/deltick
./out/deltick --filter math/sum/ --json > out/native-report.json
./out/deltick compare --filter echo --base /bin/echo --head /bin/../bin/echo
```

The last command exercises the comparison path with two names for the same executable. Each binary contains its suite. Run the example from the checkout root so it can find `./out/web_server`. The compiled CLI uses `std.perf` directly and runs without the Blood compiler. For your own workloads, compile your definitions with the [library](lib).

| Invocation | What it does |
|---|---|
| `deltick --help` | Show usage without registering or executing cases. |
| `deltick check` | Validate registrations and list IDs without launching workloads, setting up fixtures or sending requests. |
| `deltick [options]` | Execute the compiled suite. Use `--filter math/simple` for the pure microbenchmark. |
| `deltick compare --base A --head B` | Require two targets and alternate their order. The same flags also work directly on the default invocation. |

`--filter` selects a case-sensitive substring of an ID. An empty selection is an error. `--json` prints the selected IDs for `check` or one report for execution, including failed measurements. Diagnostics go to stderr. Exit codes: `0` success, `1` failed or cancelled run, incompatible evidence or failed gate, `2` invalid arguments, unreadable/malformed files or infrastructure error. Performance gates are opt-in.

### Save evidence and generate CI reports

After the quickstart builds, run the same fixed-size fixture twice:

```sh
./out/deltick --filter math/sum/32 --repeats 12 --build release \
  --save-baseline out/reference.json --base-rev before --json > out/before.json
./out/deltick --filter math/sum/32 --repeats 12 --build release \
  --baseline out/reference.json --base-rev after --max-regression-pct 5 --json > out/after.json
./out/deltick render out/after.json --markdown > out/after.md
./out/deltick render out/after.json --junit > out/after.xml
```

`--markdown`, `--junit` and `--json` select one output format. `render` reads an existing report from this build (regular file, up to 128 MiB) without registering cases or running a benchmark. Successful rendering exits 0 even for a failed report. Preserve the measurement exit code in CI. JUnit includes separate failures for `gate_errors`. `failed_samples` counts faulty measurements only.

`--save-baseline FILE` atomically replaces a compact timing file only after a successful single-side run. `--baseline FILE` reads that format (up to 16 MiB), with current observations on `base`, `head` null and `schedule` set to `single`. Baselines and reports have distinct formats. Keep trusted references: the fingerprint detects accidental differences and does not authenticate data. Matching requires the same selected registrations, case order, actual batch sizes, compiler, host configuration, build label, conditions, warmup/repeat counts, timeout, budgets, hardware mode and affinity. A changed external HTTP authority also fails the comparison. Executable path overrides and revision labels may differ. Use fixed batches or disable calibration when saving a native baseline.

`--max-regression-pct N` accepts an integer 0–10000 on a saved comparison or a live `compare`. Positive `regression.change_pct` means slower. A live run uses the median **head/base** time ratio across matched rounds. Independent runs use **current median / saved median**. The lower bound uses binomial order statistics: the largest zero-based rank `k` with `P(Binomial(n, 0.5) <= k) <= 0.05 / tails`. Live runs use one lower tail per case; independent runs divide a lower bound for current by an upper bound for saved, using two tails per case. This Bonferroni adjustment covers one invocation, assuming representative independent rounds. Repeated looks, thermal drift and correlated noise can invalidate that interpretation.

The gate fails when the lower bound strictly exceeds the limit, or explicitly reports insufficient evidence when no rank qualifies. Twelve repeats suffice to form a bound for 24 cases. A passing gate does not prove equivalence. Without a limit, saved comparisons report the change without gating; live comparisons retain their descriptive `comparison` verdict below.

## Write a suite

The [compiled example](examples/suite/main.blood) groups workloads with `describe`. `bench` takes a timed callback. `each` provides a nested scope and one typed value at a time:

```blood
priv fn define(mut s: deltick.Suite) {
    s.target_batch_ns = 100000
    s.describe("math") { b =>
        b.bench("simple") { std.u64.black_box(42u64).isqrt() }
        b.each([32u64, 1024u64]) { c, size =>
            let options = deltick.Fixture<u64, Vec<u64>, u64> {
                param: size, batch: 128, setup: range, validate: check_sum
            }
            c.fixture("sum", options) { values => sum(mut values) }
        }
    }
}

pub fn main() -> u8 {
    provide { std.sys.Host, std.sys.ProcSys, std.os.Libc, deltick.UsageSys } {
        deltick.cli(define)
    }
}
```

In another Blood project, include [lib](lib) as a workspace member. Give the executable `ffi: Ffi {}` and add `Dep { name: "deltick", allow_ffi: true }` as in [package.blood](package.blood). Use the same `main` and build that entry point as `deltick`. Discovery runs the function passed to `deltick.cli`. Rebuild after edits. There is no directory scan or runtime definition file.

### Migrating from blood-bench

Change the dependency and namespace from `bench` to `deltick`, rebuild and update executable paths. Keep `.bench()` calls, case IDs and CLI flags unchanged. New JSON uses `deltick/0.1.0`, baselines use `deltick.baseline.v1`, and the default HTTP User-Agent is `deltick/0.1`. JUnit names use `deltick` as the prefix. `render` accepts compatible `blood-bench/0.1.0` reports and preserves their recorded producer. `--baseline` accepts `blood-bench.baseline.v1` with the original producer and all the usual compatibility checks. No file migration is required. Collect a new reference if the server responds differently to the new User-Agent.

IDs combine group names, the benchmark name and parameter labels, for example `math/sum/32`. Nested `describe` calls add path components. Duplicate IDs fail validation. `each` uses the Blood display value. Use `each_named` with a label function for records. Labels and declarations run during discovery and can run again in an isolated worker; keep them deterministic and free of side effects. Put expensive preparation in `setup`. Only the selected timed body and its fixtures run in a worker.

### Functions and fixtures

`bench` repeats a scoped operation and consumes its results. The default batch is 128 calls. Set `s.target_batch_ns` before registering simple benchmarks to opt into [warmup-based calibration](#comparisons-and-run-policy). Keep these operations repeatable and use `black_box` on predictable inputs to discourage constant folding.

For correctness checks or fixed custom batches use `fixture`. Its generic arguments are parameter, fixture and result types. In the example `range(move size: u64)` creates an owned vector, `sum` takes a mutable borrow and returns a `u64`, and `check_sum` reads the size, fixture and result. The compiler checks all three signatures together. Both `math/sum` and `math/reverse` use the same options and inputs. Filter by `/32` to see both alongside the copy benchmark.

The example also uses a typed record, a custom label and explicit teardown:

```blood
b.describe("vectors") { group =>
    group.each_named([Input { size: 32, fill: 7 }], size_label) { c, input =>
        c.fixture("copy", deltick.Fixture<Input, Vec<u64>, Vec<u64>> {
            param: input, batch: 128, setup: filled,
            validate: check_copy, teardown: .Some(teardown)
        }) { values => copy_values(mut values) }
    }
}
```

The library hashes typed inputs and `param` independently of the display label. Include fixture versions or expected data in your input when changes matter. The hash cannot detect changes hidden inside setup, captured values or validation code.

Setup takes ownership of a copy of the parameter and produces a fresh fixture per operation. The timed loop passes each fixture by mutable borrow to the callback, storing results in a preallocated vector. After timing, the harness hashes results, validates every result and calls optional teardown. Return an empty string on success or a public diagnostic. Fixtures drop automatically. Fixture batch size defaults to 128 (range 1–1000000); memory scales with it. Index and checksum barriers discourage optimization. Avoid constant operations and compare several batch sizes: time includes loop, barrier and result-storage overhead.

Blood 0.0.30 stores setup, validation and teardown as noncapturing function pointers. The [suite API](lib/src/suite.blood) accepts the measured operation as a scoped closure that can borrow local values. It passes the closure directly to the [timing loop](lib/src/native.blood). Each batch runs in a fresh copy of the suite executable. Launch and setup count against the timeout and stay outside the timed interval. Worker stdout is reserved for internal communication.

## Comparisons and run policy

This smoke test compares two paths to the same command:

```sh
./out/deltick --filter echo --base /bin/echo
./out/deltick compare --filter echo --base /bin/echo --head /bin/../bin/echo
```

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

## Commands and HTTP services

```blood
s.describe("io") { b =>
    b.command("echo", deltick.Command {
        program: "/bin/echo", args: ["hello"], stdout: .Some("hello\n")
    })
    b.http("http/ok", deltick.Http {
        server: ["./out/web_server", "18080"], url: "http://127.0.0.1:18080/ok",
        ready: "/health", body: "ok", content_type: .Some("text/plain"),
        concurrency: 4, requests: 100
    })
}
```

Commands pass arguments directly to the OS. Exit `status` defaults to 0. `stdout` checks exact UTF-8 bytes. Omit it for status-only single runs or automatic byte-for-byte stdout comparison within each live pair, including warmup. Binary output is supported. Single-side saved comparisons need an explicit expectation for output validation. Stdin and stderr go to the null device. Stdout has a 16 MiB limit. Elapsed time spans launch, stdout capture and observed child exit. Validation, group cleanup and reaping occur afterwards.

The example runs a local fixture on `127.0.0.1:18080`. Change both the port argument and URL if needed. With `server`, the runner checks the local address is available, launches a foreground server, waits for readiness, runs the load and stops its own process group. The bind check and child liveness checks reduce accidental attribution; they cannot prove who owns a socket if another process races startup. Omit `server` for an existing service. External services are never stopped.

The client uses HTTP/1.1 against `localhost` or a numeric IP. No DNS, TLS, HTTP/2, redirect following or decompression. The readiness GET defaults to `/` and must return 200–399. Readiness uses a separate connection. Managed `startup_ns` measures launch to readiness. The timeout covers readiness, warmup requests and load together. Text cases check `status` (default 200) and the UTF-8 bytes of `body` (default empty). Set `content_type: .Some("text/plain")` to require exactly that header value, including any parameters, after trimming surrounding whitespace. Missing or duplicate expected headers fail.

### Binary and rotating requests

Use `inputs` for arbitrary bytes or multiple paths on the same origin. Each input supplies its own status, bytes and optional Content-Type. Omit top-level expectations in this form. Paths replace the URL path and may include a query. `--base` and `--head` replace only the origin's authority.

```blood
s.http("files", deltick.Http {
    url: "http://127.0.0.1:8080/", ready: "/health",
    concurrency: 2, requests: 100, keep_alive: true, warmup_requests: 16,
    inputs: [
        deltick.HttpInput {
            path: "/raw", bytes: [0u8, 255u8],
            content_type: .Some("application/octet-stream")
        },
        deltick.HttpInput { path: "/missing", status: 404, bytes: [] }
    ]
})
```

Lane `l` issues logical requests `l`, `l + concurrency`, … below `requests`. Request `i` uses `inputs[i % inputs.len()]`, independent of completion order. One input per lane pins a path and answer to each lane. One lane cycles through every input. Both sides start with the same schedule. Prepare expected bytes during registration, outside the load; the report fingerprints the inputs and omits the payloads.

`warmup_requests` (0–100000, default 0) runs a separate validated schedule **before each load**, including whole warmup rounds. A failed warmup invalidates the sample. Measured indices restart at zero, with fresh counters and latencies. Use `--warmup 0` for only the per-load warmup. `keep_alive` defaults to false. When enabled each lane retains its own HTTP/1.1 socket across requests and the warmup boundary, never across samples or targets. No pipelining or automatic retries. A `Connection: close` token, HTTP/1.0, EOF framing, hangup or failed validation prevents reuse. An unexpected disconnect can fail the next request.

`sample.connections` and `sample.reused_requests` count measured attempts on fresh and retained connections respectively. A warmed load can open zero new connections. The client compares received bytes incrementally, including across chunk boundaries, and verifies the final length. Validation is timed. Limits: 16 MiB per body, 64 KiB initial response headers, 1 MiB chunk framing, 32-byte hexadecimal size lines, 64 MiB total input data per case. Plain chunked, Content-Length and close-delimited responses are supported. Avoid informational responses, chunk extensions and protocol upgrades.

Each `HttpInput` accepts `method` (`GET` by default, also `POST`, `PUT`, `PATCH`, `DELETE`, `OPTIONS`), `request_body: Vec<u8>`, `headers` and `response_headers` (both `Vec<deltick.HttpHeader>` with `name` and `value`). The client owns framing, connection and authority headers. Response assertions match a single occurrence by case-insensitive name and exact trimmed value. Use disposable data: requests run during warmup as well. This is a fixed-count closed-loop schedule, with no automatic state extraction or rate pacing.

Try the [binary upload and chunked read scenario](tests/suite/main.blood) in two terminals. Stop the fixture yourself after the probe:

```sh
./out/web_server --persistent 18081
```

```sh
blood build probe.main --release -o out/probe
printf '[{"id":"persistent/scenario","max_p95_ns":50000000,"min_correct_per_second":1}]' > out/budgets.json
./out/probe --filter persistent/scenario --budgets out/budgets.json --markdown
```

Set either limit directly on `deltick.Http` or override both using `--budgets FILE` (up to 1 MiB). Each listed ID must match one selected HTTP case. Supply both integers; zero disables that limit. Every included observation on either side must meet both limits. Failures appear in `gate_errors` with side and round.

`concurrency` sets 1–128 simultaneous connections (default 1). `requests` defaults to 100 and must be at least concurrency and at most 100000. The client counts only validated responses toward `correct_per_second`. Any error invalidates the sample. Unissued requests at timeout count as errors. Raw latencies include issued failures and span connection setup through validation. Per-sample p50, p95 and p99 use nearest rank. Fewer than 100 observations give little evidence for p99.

Completion `p50_ns`, `p95_ns`, `p99_ns` and first-byte `ttfb_p50_ns`, `ttfb_p95_ns`, `ttfb_p99_ns` start at the same request attempt. TTFB ends when the client first reads response bytes; an attempt without bytes contributes only to completion. The first 4096 values of each series are retained in `sample.latency_ns` and `sample.ttfb_ns`, in completion order. `latency_histogram` and `ttfb_histogram` count all observations with sparse `{upper_ns, count}` buckets. When a series exceeds 4096, percentiles use inclusive bucket upper bounds (exact below 128 ns, at most 1.5625% above the observed rank otherwise).

## Reading the report

`results[].observations[].sample.ns` is total wall time in nanoseconds for the measured work. `base_ns` and `head_ns` summarize valid **whole samples**. Divide their medians by `operations_per_sample` for ns/op. For HTTP this is elapsed time per successful request across all workers, distinct from individual request latency. The human report shows relative median absolute deviation and flags sparse or noisy series.

`comparison` uses Blood's `std.perf.stats.analyze_ns` defaults: median paired base/head duration ratio, bootstrap 95% interval, at least six valid pairs and a 2% practical threshold. Above 1 favors head. Inspect the interval, reason and raw samples before drawing conclusions. A confidence interval cannot correct systematic bias.

Reports include OS, architecture, CPU count, timestamp, tool/compiler versions, targets, conditions and a non-cryptographic fingerprint of selected registrations. They omit argv, expected bodies and captured output. IDs, target strings, conditions and validator diagnostics are public report data. Reports are buffered in memory; choose request and repeat counts accordingly.

## Resource and lifecycle limits

- `environment` records CPU model, topology, OS/kernel, memory, affinity, load averages and available pressure signals before the run. Empty labels, null averages and zero sizes indicate unavailable data. `warnings` calls out load (one-minute average ≥0.5 per available CPU), throttling, pressure, sparse or noisy series and client saturation. These are diagnostics, including cumulative host counters, and do not determine the verdict.
- Linux `--pin N` requests a permitted CPU (0–1023) on the runner thread, inherited by children. The runner verifies placement and restores the original mask. Unsupported or denied requests fail explicitly. `--hw` requests Linux user-space instructions, cycles, branch misses and cache misses in each observation's `hardware`. These cover the runner thread and inherited child activity across the sample lifecycle, including setup and teardown. External servers are outside this scope. Counters may be multiplexed; unavailable values are null. On macOS `--hw` warns and leaves `hardware` null.

- `cpu_us` is user plus system CPU in microseconds. `peak_bytes` is peak resident memory. Commands, native workers and managed servers use `wait4` for the direct child over its lifetime, including startup and teardown. The OS may include children it waited for. This is not a process-tree total. External server metrics are unavailable.
- For an external service, `--base-pid PID` and optionally `--head-pid PID` request separate read-only **listener** metrics. Use only a known, dedicated same-user listener bound to `127.0.0.1` on macOS. `sample.listener` is null by default, on unsupported platforms or when attribution fails. The runner checks the named process's listening socket and identity on both sides of the measured load. It never signals or reaps that process. The listener may be a proxy. `listener.cpu_us` is the process CPU delta between snapshots, including unrelated activity. `rss_before_bytes` and `rss_after_bytes` are resident sizes at those instants, not a peak. These measurements exclude child processes. External `sample.cpu_us` and `sample.peak_bytes` stay at `-1`.
- HTTP `client_cpu_us` is process CPU consumed during load. `client_peak_bytes` is the runner's lifetime high-water mark, including prior samples. `client_cpu_busy` flags CPU time at least 90% of load wall time; check whether the single-threaded client is limiting throughput. Run the library in a dedicated process.
- Native `heap_allocs`, `heap_bytes` and `buffer_copies` use `std.perf.Span` counters for the timed thread and whole batch. They count cumulative Blood allocations, allocated bytes and buffer copies. `null` means unavailable. CPU and RSS use `-1` for unavailable measurements. Warmups cannot preserve worker-local state across processes. The CLI does not collect live heap profiles, call stacks or assembly.
- The runner monitors INT, TERM and HUP between samples. Cancellation waits for the current sample to finish or time out, then stops scheduling. Owned process groups are forcibly cleaned up. A process that creates a new session or leaves the group can escape. An uncatchable kill or a harness crash can interrupt cleanup. Use foreground servers and isolated test data.
- Target: 64-bit macOS and Linux. Verified on Apple Silicon macOS; Linux remains unverified. The library uses Blood's standard POSIX services, a `getrusage` binding for the 64-bit Darwin/Linux ABI and Darwin `libproc` for optional listener snapshots. No Windows support.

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

## Verification

After the quickstart builds:

```sh
blood check
blood lint
blood test --engine native --dev
blood test --engine native --release
blood build probe.main --release -o out/probe
sh tests/e2e.sh
```

The integration script uses a POSIX shell and `jq` for test assertions, and Blood for a negative compilation test. It exercises the [second suite](tests/suite/main.blood), timeouts, group cleanup, cancellation, stale fixtures, invalid pairs, JSON reports and loopback HTTP on ports 18080–18082. Run one integration script at a time. See [the runner tests](lib/src/runner_tests.blood) for using `deltick.Suite` and `deltick.run` directly from Blood.
