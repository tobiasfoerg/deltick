# Benchmark coverage on Blood 0.0.30

The comparison below uses upstream documentation and the pinned compiler's API. All implementations here use Blood and its standard services plus the host bindings in `lib/package.blood`. No external benchmark runner, imported implementation or new runtime dependency is involved.

| Reference | Covered here | Remaining differences |
|---|---|---|
| [bbench](https://github.com/anomalyco/blood/blob/v0.0.30/apps/bbench/README.md) (Blood 0.0.30, MIT) | Binary stdout parity in each pair, ABBA scheduling, host/load warnings, opt-in Linux PMU and affinity, reference files and regression gates | Two targets only. No randomized multi-command scheduling, ISA inspection, epoch lock or sorted-output mode. Capture and exact comparison are bounded to 16 MiB. |
| [bloodwrk](https://github.com/mcroydon/bloodwrk) (0.0.28, MIT) | Persistent concurrent HTTP/1.1, typed multi-route requests, bounded TTFB and completion histograms, throughput and latency limits | One closed-loop poller. No open-loop pacing, coordinated-omission correction, interactive display, TLS or HTTP/2. Bucket width and raw sample retention differ. |
| [sweat](https://github.com/krimvp/sweat/tree/load-tester) (0.0.25, no license declared) | Deterministic typed steps, response assertions, per-case budgets and JUnit | Behavior reference only. No scripting language, cookie jar, dynamic variable extraction or virtual-user think time. |
| [blood-bench-compare](https://github.com/jackrdye/blood-bench-compare) (0.0.28, MIT or Apache-2.0) | Markdown, JSON, saved timing comparisons, missing-case checks and exit status | Uses compiled cases and a dedicated reference schema. No foreign benchmark-output importer. |

## Transport boundary

Blood 0.0.30 has a [pooled HTTP/1.1 reactor](https://github.com/anomalyco/blood/blob/v0.0.30/pkg/http/h1/outbound_reactor.blood) and a separate [HTTP/2 socket API](https://github.com/anomalyco/blood/blob/v0.0.30/pkg/http/h2/socket.blood). The former shares a pool and cannot guarantee lane-to-socket affinity. The latter requires a stream scheduler, per-stream clocks and distinct connection metrics. Neither is a transparent substitute for the measured lane model.

Verified TLS would also need a provider such as [tls.awslc](https://github.com/anomalyco/blood/blob/v0.0.30/pkg/tls/awslc/README.md), trust roots, hostname and time checks, provider-specific FFI grants and a native archive. On the existing manifests, `blood pkg add http --dry-run` and `blood pkg add tls.awslc --dry-run` both reported missing capabilities on consumers of `bench`. Adding these dependencies directly would change every consumer's permissions. This revision accepts plain HTTP only. There is no downgrade path or certificate bypass.

## Interpreting evidence

The [CLI examples and measurement policy](../README.md#save-evidence-and-generate-ci-reports) describe both saved and paired comparisons. Keep benchmark conditions stable and use a separate reference for different hardware or transport settings. macOS verification covers the unavailable-counter and rejected-affinity paths. Live Linux PMU and CPU placement still require verification on a Linux host.
