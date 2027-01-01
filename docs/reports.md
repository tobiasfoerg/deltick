# Reports and CI

Start with the [quickstart](../README.md#quickstart) and [CLI reference](cli.md).

## Save evidence and generate CI reports

Run the same fixed-size fixture twice:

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

## Regression gates

`--max-regression-pct N` accepts an integer 0–10000 on a saved comparison or a live `compare`. Positive `regression.change_pct` means slower. A live run uses the median **head/base** time ratio across matched rounds. Independent runs use **current median / saved median**. The lower bound uses binomial order statistics: the largest zero-based rank `k` with `P(Binomial(n, 0.5) <= k) <= 0.05 / tails`. Live runs use one lower tail per case; independent runs divide a lower bound for current by an upper bound for saved, using two tails per case. This Bonferroni adjustment covers one invocation, assuming representative independent rounds. Repeated looks, thermal drift and correlated noise can invalidate that interpretation.

The gate fails when the lower bound strictly exceeds the limit, or explicitly reports insufficient evidence when no rank qualifies. Twelve repeats suffice to form a bound for 24 cases. A passing gate does not prove equivalence. Without a limit, saved comparisons report the change without gating; live comparisons retain their descriptive `comparison` verdict below.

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

[Back to Deltick](../README.md)
