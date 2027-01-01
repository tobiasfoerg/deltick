# blood-bench

Benchmark commands, HTTP services and native functions. Write the suite in Blood, compile it once and use that executable to check, run or compare workloads. See the [original scope](SCOPE.md) for design goals.

## Quickstart

Build with **Blood 0.0.30** and its native build prerequisites. The compiled executable runs without a Blood compiler or script runtime. It uses `std.perf` directly and starts only the selected workload processes and its own isolated workers. Run these commands from the repository root:

```sh
mkdir -p out
blood build cli.main --release -o out/blood-bench
blood build web_server.main --release -o out/web_server
./out/blood-bench check
./out/blood-bench
./out/blood-bench --filter math/sum/ --json > out/native-report.json
./out/blood-bench compare --filter echo --base /bin/echo --head /bin/../bin/echo
```

| Invocation | What it does |
|---|---|
| `blood-bench --help` | Show usage without registering or executing cases. |
| `blood-bench check` | Validate registrations and list IDs without launching workloads, setting up fixtures or sending requests. |
| `blood-bench [options]` | Execute the compiled suite. Use `--filter math/simple` for the pure microbenchmark. |
| `blood-bench compare --base A --head B` | Require two targets and alternate their order. The same flags also work directly on the default invocation. |

`--filter` selects a case-sensitive substring of an ID. An empty selection is an error. `--json` prints the selected IDs for `check` or one report for execution, including failed measurements. Diagnostics go to stderr. Exit codes: `0` success, `1` failed or cancelled run, `2` invalid input or infrastructure error. An inconclusive result or slowdown does not fail CI.

## Write a suite

The [compiled example](examples/suite/main.blood) groups workloads with `describe`. `bench` takes a timed callback. `each` provides a nested scope and one typed value at a time:

```blood
priv fn define(mut s: bench.Suite) {
    s.target_batch_ns = 100000
    s.describe("math") { b =>
        b.bench("simple") { std.u64.black_box(42u64).isqrt() }
        b.each([32u64, 1024u64]) { c, size =>
            let options = bench.Fixture<u64, Vec<u64>, u64> {
                param: size, batch: 128, setup: range, validate: check_sum
            }
            c.fixture("sum", options) { values => sum(mut values) }
        }
    }
}

pub fn main() -> u8 {
    provide { std.sys.Host, std.sys.ProcSys, std.os.Libc, bench.UsageSys } {
        bench.cli(define)
    }
}
```

In another Blood project, include [lib](lib) as a workspace member. Give the executable `ffi: Ffi {}` and depend on `bench` with `allow_ffi: true` as in [package.blood](package.blood). Use the same `main` and build that entry point as `blood-bench`. Discovery runs the function passed to `bench.cli`. Rebuild after edits. There is no directory scan or runtime definition file.

IDs combine group names, the benchmark name and parameter labels, for example `math/sum/32`. Nested `describe` calls add path components. Duplicate IDs fail validation. `each` uses the Blood display value. Use `each_named` with a label function for records. Labels and declarations run during discovery and can run again in an isolated worker; keep them deterministic and free of side effects. Put expensive preparation in `setup`. Only the selected timed body and its fixtures run in a worker.

### Functions and fixtures

`bench` repeats a scoped operation and consumes its results. The default batch is 128 calls. Set `s.target_batch_ns` before registering simple benchmarks to opt into [warmup-based calibration](#comparisons-and-run-policy). Keep these operations repeatable and use `black_box` on predictable inputs to discourage constant folding.

For correctness checks or fixed custom batches use `fixture`. Its generic arguments are parameter, fixture and result types. In the example `range(move size: u64)` creates an owned vector, `sum` takes a mutable borrow and returns a `u64`, and `check_sum` reads the size, fixture and result. The compiler checks all three signatures together. Both `math/sum` and `math/reverse` use the same options and inputs. Filter by `/32` to see both alongside the copy benchmark.

The example also uses a typed record, a custom label and explicit teardown:

```blood
b.describe("vectors") { group =>
    group.each_named([Input { size: 32, fill: 7 }], size_label) { c, input =>
        c.fixture("copy", bench.Fixture<Input, Vec<u64>, Vec<u64>> {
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
./out/blood-bench --filter echo --base /bin/echo
./out/blood-bench compare --filter echo --base /bin/echo --head /bin/../bin/echo
```

For native comparisons, compile the same suite against each revision. For example, with two builds in `out/`:

```sh
./out/blood-bench compare --filter sum/ --base ./out/base --head ./out/head --json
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

Cases run serially. Each comparison round runs both sides, alternating base/head then head/base. The measured order restarts after warmup. A failed side excludes its whole pair; a failed warmup also fails the run. Raw observations retain order, side, round, warmup and inclusion flags. To measure a first invocation, use zero warmups and one single-version repeat. Each command, managed server and native worker gets a fresh process. Warmups may prime shared caches; no disk cache flushing, CPU pinning or external state reset is performed.

## Commands and HTTP services

```blood
s.describe("io") { b =>
    b.command("echo", bench.Command {
        program: "/bin/echo", args: ["hello"], stdout: .Some("hello\n")
    })
    b.http("http/ok", bench.Http {
        server: ["./out/web_server", "18080"], url: "http://127.0.0.1:18080/ok",
        ready: "/health", body: "ok", content_type: .Some("text/plain"),
        concurrency: 4, requests: 100
    })
}
```

Commands pass arguments directly to the OS. Exit `status` defaults to 0. Omit `stdout` to check only status. Stdin and stderr go to the null device. Stdout has a 16 MiB limit and uses Blood's lossy UTF-8 decoding. Elapsed time spans launch, stdout capture and observed child exit. Validation, group cleanup and reaping occur afterwards.

The example runs a local fixture on `127.0.0.1:18080`. Change both the port argument and URL if needed. With `server`, the runner checks the local address is available, launches a foreground server, waits for readiness, runs the load and stops its own process group. The bind check and child liveness checks reduce accidental attribution; they cannot prove who owns a socket if another process races startup. Omit `server` for an existing service. External services are never stopped.

The client uses HTTP/1.1 GET against `localhost` or a numeric IP. No DNS, TLS, redirect following or decompression. The readiness path defaults to `/` and must return 200–399. Readiness uses a separate connection. Managed `startup_ns` measures launch to readiness. The timeout covers readiness, warmup requests and load together. Text cases check `status` (default 200) and the UTF-8 bytes of `body` (default empty). Set `content_type: .Some("text/plain")` to require exactly that header value, including any parameters, after trimming surrounding whitespace. Missing or duplicate expected headers fail.

### Binary and rotating requests

Use `inputs` for arbitrary bytes or multiple paths on the same origin. Each input supplies its own status, bytes and optional Content-Type. Omit top-level expectations in this form. Paths replace the URL path and may include a query. `--base` and `--head` replace only the origin's authority.

```blood
s.http("files", bench.Http {
    url: "http://127.0.0.1:8080/", ready: "/health",
    concurrency: 2, requests: 100, keep_alive: true, warmup_requests: 16,
    inputs: [
        bench.HttpInput {
            path: "/raw", bytes: [0u8, 255u8],
            content_type: .Some("application/octet-stream")
        },
        bench.HttpInput { path: "/missing", status: 404, bytes: [] }
    ]
})
```

Lane `l` issues logical requests `l`, `l + concurrency`, … below `requests`. Request `i` uses `inputs[i % inputs.len()]`, independent of completion order. One input per lane pins a path and answer to each lane. One lane cycles through every input. Both sides start with the same schedule. Prepare expected bytes during registration, outside the load; the report fingerprints the inputs and omits the payloads.

`warmup_requests` (0–100000, default 0) runs a separate validated schedule **before each load**, including whole warmup rounds. A failed warmup invalidates the sample. Measured indices restart at zero, with fresh counters and latencies. Use `--warmup 0` for only the per-load warmup. `keep_alive` defaults to false. When enabled each lane retains its own HTTP/1.1 socket across requests and the warmup boundary, never across samples or targets. No pipelining or automatic retries. A `Connection: close` token, HTTP/1.0, EOF framing, hangup or failed validation prevents reuse. An unexpected disconnect can fail the next request.

`sample.connections` and `sample.reused_requests` count measured attempts on fresh and retained connections respectively. A warmed load can open zero new connections. The client compares received bytes incrementally, including across chunk boundaries, and verifies the final length. Validation is timed; latencies measure completion of the full response. They do not measure first-byte latency. Limits: 16 MiB per body, 64 KiB initial headers, 1 MiB chunk framing, 32-byte hexadecimal size lines, 64 MiB total input paths and bytes per case. Plain chunked, Content-Length and close-delimited responses are supported. Avoid informational responses, chunk extensions and protocol upgrades.

`concurrency` sets 1–128 simultaneous connections (default 1). `requests` defaults to 100 and must be at least concurrency and at most 100000. The client counts only validated responses toward `correct_per_second`. Any error invalidates the sample. Unissued requests at timeout count as errors. Raw latencies include issued failures and span connection setup through validation. Per-sample p50, p95 and p99 use nearest rank. Fewer than 100 observations give little evidence for p99.

## Reading the report

`results[].observations[].sample.ns` is total wall time in nanoseconds for the measured work. `base_ns` and `head_ns` summarize valid **whole samples**. Divide their medians by `operations_per_sample` for ns/op. For HTTP this is elapsed time per successful request across all workers, distinct from individual request latency. The human report shows relative median absolute deviation and flags sparse or noisy series.

`comparison` uses Blood's `std.perf.stats.analyze_ns` defaults: median paired base/head duration ratio, bootstrap 95% interval, at least six valid pairs and a 2% practical threshold. Above 1 favors head. Inspect the interval, reason and raw samples before drawing conclusions. A confidence interval cannot correct systematic bias.

Reports include OS, architecture, CPU count, timestamp, tool/compiler versions, targets, conditions and a non-cryptographic fingerprint of selected registrations. They omit argv, expected bodies and captured output. IDs, target strings, conditions and validator diagnostics are public report data. Reports are buffered in memory; choose request and repeat counts accordingly.

## Resource and lifecycle limits

- `cpu_us` is user plus system CPU in microseconds. `peak_bytes` is peak resident memory. Commands, native workers and managed servers use `wait4` for the direct child over its lifetime, including startup and teardown. The OS may include children it waited for. This is not a process-tree total. External server metrics are unavailable.
- For an external service, `--base-pid PID` and optionally `--head-pid PID` request separate read-only **listener** metrics. Use only a known, dedicated same-user listener bound to `127.0.0.1` on macOS. `sample.listener` is null by default, on unsupported platforms or when attribution fails. The runner checks the named process's listening socket and identity on both sides of the measured load. It never signals or reaps that process. The listener may be a proxy. `listener.cpu_us` is the process CPU delta between snapshots, including unrelated activity. `rss_before_bytes` and `rss_after_bytes` are resident sizes at those instants, not a peak. These measurements exclude child processes. External `sample.cpu_us` and `sample.peak_bytes` stay at `-1`.
- HTTP `client_cpu_us` is process CPU consumed during load. `client_peak_bytes` is the runner's lifetime high-water mark, including prior samples. `client_cpu_busy` flags CPU time at least 90% of load wall time; check whether the single-threaded client is limiting throughput. Run the library in a dedicated process.
- Native `heap_allocs`, `heap_bytes` and `buffer_copies` use `std.perf.Span` counters for the timed thread and whole batch. They count cumulative Blood allocations, allocated bytes and buffer copies. `null` means unavailable. CPU and RSS use `-1` for unavailable measurements. Warmups cannot preserve worker-local state across processes. The CLI does not collect live heap profiles, call stacks or assembly.
- The runner monitors INT, TERM and HUP between samples. Cancellation waits for the current sample to finish or time out, then stops scheduling. Owned process groups are forcibly cleaned up. A process that creates a new session or leaves the group can escape. An uncatchable kill or a harness crash can interrupt cleanup. Use foreground servers and isolated test data.
- Target: 64-bit macOS and Linux. Verified on Apple Silicon macOS; Linux remains unverified. The library uses Blood's standard POSIX services, a `getrusage` binding for the 64-bit Darwin/Linux ABI and Darwin `libproc` for optional listener snapshots. No Windows support.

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

The integration script uses a POSIX shell and `jq` for test assertions, and Blood for a negative compilation test. It exercises the [second suite](tests/suite/main.blood), timeouts, group cleanup, cancellation, stale fixtures, invalid pairs, JSON reports and loopback HTTP on ports 18080–18082. Run one integration script at a time. See [the runner tests](lib/src/runner_tests.blood) for using `bench.Suite` and `bench.run` directly from Blood.
