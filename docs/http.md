# Commands and HTTP services

Inside your [suite definition](suites.md), register a command and a local HTTP benchmark:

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

## Local HTTP fixture

From the checkout root, after the [quickstart](../README.md#quickstart):

```sh
blood build web_server.main --release -o out/web_server
./out/deltick --filter io/http/ok
```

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

Try the [binary upload and chunked read scenario](../tests/suite/main.blood) in two terminals. Stop the fixture yourself after the probe:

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

[Back to Deltick](../README.md)
