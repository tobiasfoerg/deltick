# blood-bench

Original project scope for discussion. See [README.md](README.md) for what the current implementation supports.

## Confirmed goals

Build a native Blood benchmarking tool for local use and CI. The tool should run without Bun, Node.js or Python. Commands and HTTP services may use any language and bring their own runtime.

Support three kinds of workloads:

- **Commands and executables.** Measure elapsed time from launch to exit. Validate the exit status and expected output. Distinguish a cold first invocation from repeated runs after warmup. Record which state was reset or reused; a fresh process alone says nothing about filesystem caches. Identify whether resource measurements cover the direct child or its process tree.
- **Long-running HTTP services.** Target an existing server or start and manage one. Check readiness before applying load. Validate the expected status and response body for each route. Report concurrency, successful requests per second, errors and p50, p95 and p99 request latency. Measure managed startup to readiness separately from steady-state traffic. Distinguish the load generator’s CPU and memory from the server’s, and flag signs of client saturation.
- **Native Blood functions.** Define the work per operation. Keep setup and teardown outside the timed interval unless explicitly included. Batch short operations to reduce timing overhead, record the batch size and consume results so the optimizer cannot simply discard the work. Report time per operation and, where measurable, allocations and bytes per operation.

## What makes a result useful

**Comparable runs.** Measure one version to establish a baseline, or compare base and head in matched pairs. Use the same inputs, build settings, resource limits and state-reset policy. Run versions separately and vary which goes first to reduce order effects. Record warmup and repeat counts. Keep warmup observations separate and restore the declared initial state for each cold sample.

**Visible evidence.** Keep raw observations with units, sample order, pair membership and validation outcomes. Summarize typical performance, variation and uncertainty in the change. Flag noisy or sparse results, especially tail percentiles. Leave the statistical method and decision thresholds open.

**Bounded failures.** Bound readiness, sample execution and cleanup with timeouts. On failure or cancellation, stop only processes the tool started, including owned descendants where the platform allows. Report incomplete cleanup. Preserve diagnostics, mark invalid samples and incomplete pairs, and exclude them from speed comparisons. Show request failures alongside throughput so a broken route cannot look like a speedup.

**Attributable resources.** Distinguish wall time, CPU time and peak resident memory. Label the process or group measured, collection method and platform limits. Mark unavailable measurements explicitly, especially for external servers. Never substitute client usage for missing server data.

**Reproducible reports.** Provide a short local and CI summary plus machine-readable results with raw observations. Include workload and revision identifiers, tool and compiler versions, build mode, OS, hardware, relevant limits and run conditions. Omit secrets and private payloads.

## Proposed priorities

1. Establish validation, bounded cleanup and repeatable single-version command runs. Add paired comparisons and reporting on the same workloads.
2. Exercise those rules against managed and external HTTP services, focusing on readiness and resource attribution.
3. Check native function measurements against optimizer effects, timing overhead and the allocation data Blood can expose.

## Acceptance examples

- A command prints incorrect output and leaves a helper running. The run reports the failed check, bounds cleanup and identifies any surviving owned process it can detect.
- A managed server starts slowly but serves requests quickly. The report shows both measurements separately. Against an external server, the same test leaves the server running and labels unavailable server metrics.
- A function benchmark produces a checked result across multiple batch sizes. The report makes it possible to spot a per-operation estimate that changes materially with batch size.
- A paired run loses one head sample to a timeout. The summary shows the incomplete pair, and the raw observations explain why it was excluded.

## Non-goals

Distributed load generation, production monitoring, automatic machine tuning, guaranteed cold system caches and universal CI regression thresholds are outside this scope.

## Open questions

- Which operating systems should be supported first, and what process-tree accounting and cleanup guarantees can each provide?
- How much evidence should CI require before calling a change a regression?
- Which Blood build modes can expose allocation counts without materially changing the timed work?
