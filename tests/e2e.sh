#!/bin/sh
# Run from the repository root with the CLI, probe and fixture server built under out/.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
abs_path() {
    case $1 in
        /*) printf '%s\n' "$1" ;;
        *) printf '%s/%s\n' "$root" "$1" ;;
    esac
}
bench=$(abs_path "${DELTICK:-${BENCH:-./out/deltick}}")
probe=$(abs_path "${PROBE:-./out/probe}")
web=$(abs_path "${WEB_SERVER:-./out/web_server}")
tmp=$(mktemp -d "${TMPDIR:-/tmp}/deltick-e2e.XXXXXXXX")
server=
other=
runner=
cleanup() {
    for p in ${server:-} ${other:-} ${runner:-}; do
        [ -n "$p" ] || continue
        kill "$p" 2>/dev/null || :
        wait "$p" 2>/dev/null || :
    done
    rm -rf "$tmp"
}
trap cleanup 0
trap 'exit 130' INT TERM

expect() {
    want=$1
    shift
    got=0
    "$@" >"$tmp/report" || got=$?
    if [ "$got" != "$want" ]; then
        cat "$tmp/report" >&2
        echo "expected exit $want, got $got: $*" >&2
        exit 1
    fi
}

probe_run() {
    (cd "$tmp" && exec "$probe" "$@")
}

# The root definition exposes exactly the example cases and validates without
# launching anything. Legacy positional files are not accepted.
expect 0 "$bench" check --json
jq -e '. == ["io/echo", "io/http/ok", "math/simple", "math/sum/32", "math/reverse/32", "math/sum/1024", "math/reverse/1024", "math/vectors/copy/32"]' "$tmp/report"

touch "$tmp/legacy.json"
for verb in check ''; do
    got=0
    "$bench" ${verb:+"$verb"} "$tmp/legacy.json" >"$tmp/bad.out" 2>"$tmp/bad.err" || got=$?
    if [ "$got" != 2 ] || [ -s "$tmp/bad.out" ] || [ ! -s "$tmp/bad.err" ]; then
        echo "expected $verb to reject a positional .json argument" >&2
        cat "$tmp/bad.out" "$tmp/bad.err" >&2
        exit 1
    fi
done

expect 0 "$bench" --help
grep -q '^Usage: deltick' "$tmp/report"
for verb in run bench profile unknown; do
    expect 2 "$bench" "$verb" 2>"$tmp/err"
    test ! -s "$tmp/report"
    grep -q 'unknown command' "$tmp/err"
done
expect 2 "$bench" compare --filter echo --base /bin/echo 2>"$tmp/err"
grep -q 'requires --base and --head' "$tmp/err"

got=0
"$bench" check --filter echo --base /bin/echo --head /bin/echo >"$tmp/dup.out" 2>"$tmp/dup.err" || got=$?
if [ "$got" != 2 ] || [ -s "$tmp/dup.out" ] || [ ! -s "$tmp/dup.err" ]; then
    echo "expected duplicate base and head targets to be rejected" >&2
    cat "$tmp/dup.out" "$tmp/dup.err" >&2
    exit 1
fi

got=0
probe_run check --filter fail/hang --json >"$tmp/check.json" 2>"$tmp/check.err" || got=$?
if [ "$got" != 0 ]; then
    cat "$tmp/check.json" "$tmp/check.err" >&2
    exit 1
fi
jq -e '. == ["fail/hang"]' "$tmp/check.json"
if [ -e "$tmp/hang.pid" ] || [ -e "$tmp/hang-child.pid" ]; then
    echo "check launched the hanging command" >&2
    exit 1
fi

# Default single-version run covers commands, typed native cases and a managed
# HTTP server.
mkdir -p "$tmp/out"
ln -s "$web" "$tmp/out/web_server"
run_default() {
    (cd "$tmp" && PATH=/nonexistent BLOOD=/nonexistent exec "$bench" "$@")
}
expect 0 run_default
grep -q 'math/simple (native)' "$tmp/report"
expect 0 run_default --json
jq -e '
    .ok and .warmup == 1 and .repeats == 6 and .timeout_ms == 5000 and
    (.suite_fingerprint | type == "string" and length > 0) and
    (.results | length) == 8 and
    all(.results[]; .failed_samples == 0 and .excluded_rounds == 0) and
    ([.results[] | select(.id == "io/echo")][0] |
        .kind == "command" and .operations_per_sample == 1 and
        .base_ns.count == 6 and (.observations | length) == 7 and
        .observations[0].warmup and (.observations[0].included | not) and
        all(.observations[1:][]; (.warmup | not) and .included and .sample.error == "")) and
    all(.results[] | select(.kind == "native");
        (.operations_per_sample > 1 and .base_ns.count == 6) and
        (.operations_per_sample as $ops |
            all(.observations[];
                .sample.operations == (if .warmup then 128 else $ops end) and .sample.error == "" and
                .sample.heap_allocs != null and .sample.heap_bytes != null and .sample.buffer_copies != null and
                .sample.peak_bytes > 0))) and
    all(.results[] | select(.kind != "native"); all(.observations[]; .sample.buffer_copies == null)) and
    ([.results[] | select(.id == "math/vectors/copy/32")][0] |
        .target_batch_ns == 0 and .operations_per_sample == 128 and
        all(.observations[];
            .sample.buffer_copies >= .sample.operations and
            .sample.heap_allocs >= .sample.operations and
            .sample.heap_bytes >= (.sample.operations * 32 * 8))) and
    ([.results[] | select(.id == "io/http/ok")][0] |
        .kind == "http" and .operations_per_sample == 100 and .concurrency == 4 and
        .base_ns.count == 6 and
        all(.observations[];
            .sample.startup_ns > 0 and .sample.operations == 100 and .sample.errors == 0 and
            .sample.cpu_us >= 0 and .sample.peak_bytes > 0 and
            .sample.client_cpu_us >= 0 and .sample.client_peak_bytes > 0 and
            .correct_per_second > 0 and .p50_ns <= .p95_ns and .p95_ns <= .p99_ns))
' "$tmp/report"

expect 0 "$bench" --filter /32 --warmup 0 --repeats 1 --timeout-ms 2000 --json
jq -e '
    .ok and .warmup == 0 and .repeats == 1 and .timeout_ms == 2000 and
    ((.results | map(.id) | sort) == ["math/reverse/32", "math/sum/32", "math/vectors/copy/32"]) and
    all(.results[];
        .base_ns.count == 1 and (.observations | length) == 1 and
        .observations[0].included and (.observations[0].warmup | not))
' "$tmp/report"

# Paired commands replace argv[0], alternate order, record labels and exclude
# failed pairs.
ln -s /bin/echo "$tmp/echo-base"
ln -s /bin/echo "$tmp/echo-head"
expect 1 probe_run compare --filter parity --base /bin/echo --head /usr/bin/true --warmup 0 --repeats 2 --json
jq -e '(.ok | not) and .results[0].excluded_rounds == 2 and
    all(.results[0].observations[]; .included == false)' "$tmp/report"
expect 0 "$bench" --filter echo --hw --repeats 1 --json
jq -e '.ok and .hardware_requested and .schedule == "single" and .environment.available_cpus > 0' "$tmp/report"
if [ "$(uname -s)" = Darwin ]; then
    jq -e '.environment.affinity == "unavailable" and
      .results[0].observations[0].hardware == null and any(.warnings[]; contains("hardware counters unavailable"))' "$tmp/report"
    expect 1 "$bench" --filter echo --pin 0 --json
    jq -e '(.ok | not) and (.results | length) == 0 and (.error | contains("Linux"))' "$tmp/report"
elif [ "$(uname -s)" = Linux ]; then
    # Hardware counters either work or degrade to a null sample plus warning.
    jq -e '
      .ok and
      (.environment.affinity | type == "string" and length > 0 and . != "unavailable") and
      (if .results[0].observations[0].hardware == null then
          any(.warnings[]; contains("hardware counters unavailable"))
       else
          (.results[0].observations[0].hardware | type == "object")
       end)
    ' "$tmp/report"
    cpu=$(jq -r '.environment.affinity' "$tmp/report")
    cpu=${cpu%%,*}
    cpu=${cpu%%-*}
    expect 0 "$bench" --filter echo --pin "$cpu" --repeats 1 --json
    jq -e --argjson cpu "$cpu" '
      .ok and .pin_cpu == $cpu and .environment.affinity == ($cpu | tostring)
    ' "$tmp/report"
fi
expect 0 "$bench" compare --filter echo --base "$tmp/echo-base" --head "$tmp/echo-head" \
    --warmup 0 --repeats 6 --base-rev a --head-rev b --build release --json
jq -e --arg base "$tmp/echo-base" --arg head "$tmp/echo-head" '
    .ok and .build == "release" and .base_rev == "a" and .head_rev == "b" and
    .base == $base and .head == $head and .warmup == 0 and .repeats == 6 and
    (.results | length) == 1 and .results[0].id == "io/echo" and
    .results[0].base_ns.count == 6 and .results[0].head_ns.count == 6 and
    .results[0].comparison != null and
    ([.results[0].observations[] | select(.included) | .side][0:4] == ["base", "head", "head", "base"])
' "$tmp/report"

cp "$tmp/report" "$tmp/pair.json"
jq -e '.tool | test("^deltick/[0-9]+\\.[0-9]+\\.[0-9]+$")' "$tmp/report"
jq '.tool="blood-bench/0.1.0"' "$tmp/pair.json" >"$tmp/old-report.json"
expect 0 "$bench" render "$tmp/old-report.json" --markdown
grep -q '^# Deltick report' "$tmp/report"
grep -q 'blood-bench/0.1.0' "$tmp/report"
expect 0 "$bench" render "$tmp/pair.json" --markdown
grep -q 'io/echo' "$tmp/report"
expect 0 "$bench" render "$tmp/pair.json" --junit
grep -q '<testsuite name="deltick"' "$tmp/report"
grep -q '<testcase' "$tmp/report"
expect 2 "$bench" --json --markdown 2>"$tmp/err"
expect 2 "$bench" --max-regression-pct 5 2>"$tmp/err"
expect 2 "$bench" compare --base x --head y --max-regression-pct 0.1 2>"$tmp/err"
expect 0 "$bench" --filter echo --base "$tmp/echo-base" --repeats 12 --save-baseline "$tmp/base.json" --base-rev old --json
jq -e '.schema == "deltick.baseline.v1" and (.context | fromjson | .[0] | startswith("deltick/"))' "$tmp/base.json"
jq '.schema="blood-bench.baseline.v1" | .context |= (fromjson | .[0]="blood-bench/0.1.0" | tojson)' "$tmp/base.json" >"$tmp/old-base.json"
expect 0 "$bench" --filter echo --repeats 12 --baseline "$tmp/old-base.json" --json
jq -e '.ok and .baseline_rev == "old"' "$tmp/report"
jq '.schema="blood-bench.baseline.v1"' "$tmp/base.json" >"$tmp/wrong-producer.json"
expect 1 "$bench" --filter echo --repeats 12 --baseline "$tmp/wrong-producer.json" --json
expect 0 "$bench" --filter echo --base "$tmp/echo-head" --repeats 12 --baseline "$tmp/base.json" --json
jq -e '.ok and .baseline_rev == "old" and (.results[0].regression.method | contains("independent"))' "$tmp/report"
printf '{not-json' >"$tmp/bad.json"
expect 2 "$bench" --filter echo --baseline "$tmp/bad.json" 2>"$tmp/err"
expect 2 "$bench" render "$tmp/bad.json" --junit 2>"$tmp/err"
for mutation in '.cases=[]' '.cases[0].ns[0]=0' '.cases[0].id="other"' '.cases[0].operations=7' '.context="stale"'; do
    jq "$mutation" "$tmp/base.json" >"$tmp/bad.json"
    expect 1 "$bench" --filter echo --repeats 12 --baseline "$tmp/bad.json" --json
    jq -e '(.ok | not) and (.gate_errors | length) > 0' "$tmp/report"
done
# Deliberately tiny positive reference durations give a deterministic slowdown.
jq '.cases[0].ns |= map(1)' "$tmp/base.json" >"$tmp/fast.json"
expect 1 "$bench" --filter echo --repeats 12 --baseline "$tmp/fast.json" --max-regression-pct 5 --json
jq -e '(.ok | not) and .results[0].regression.lower_pct > 5 and .results[0].failed_samples == 0' "$tmp/report"
cp "$tmp/report" "$tmp/gate.json"
expect 0 "$bench" render "$tmp/gate.json" --junit
grep -q '<failure' "$tmp/report"
expect 1 "$bench" compare --filter echo --base "$tmp/echo-base" --head "$tmp/echo-head" --repeats 2 --max-regression-pct 10 --json
jq -e '.results[0].regression.verdict == "insufficient evidence"' "$tmp/report"
expect 1 "$bench" --filter echo --base /usr/bin/false --warmup 0 --repeats 1 --json
jq -e '
    (.ok | not) and (.results | length) == 1 and
    .results[0].id == "io/echo" and .results[0].failed_samples == 1
' "$tmp/report"

expect 1 "$bench" --filter echo --base "$tmp/echo-base" --head /usr/bin/false \
    --warmup 0 --repeats 6 --json
jq -e '
    (.ok | not) and (.results | length) == 1 and
    .results[0].excluded_rounds == 6 and .results[0].comparison == null and
    (.results[0].observations | length) == 12 and
    all(.results[0].observations[]; .included == false)
' "$tmp/report"

# Paired native workers use the suite executable on each side. A stale worker
# from the probe suite shares sum/32 but has a different typed fingerprint.
ln -s "$bench" "$tmp/bench-head"
expect 0 run_default --filter math/sum/32 --base "$bench" --save-baseline "$tmp/native.json" --json
expect 0 run_default --filter math/sum/32 --base "$tmp/bench-head" --baseline "$tmp/native.json" --json
jq -e '.ok and .head == null and .schedule == "single" and .results[0].regression.lower_pct != null' "$tmp/report"
expect 0 run_default compare --filter math/simple --base "$bench" --head "$tmp/bench-head" \
    --warmup 2 --repeats 2 --json
jq -e '.ok and (.results[0] |
    .target_batch_ns == 100000 and (.operations_per_sample as $n |
        $n >= 128 and $n <= 65536 and
        (.observations | length) == 8 and
        all(.observations[:2][]; .warmup and .sample.operations == 128) and
        all(.observations[2:][]; .sample.operations == $n)))' "$tmp/report"
expect 0 run_default --filter math/simple --warmup 0 --repeats 1 --json
jq -e '.ok and .results[0].operations_per_sample == 128' "$tmp/report"
expect 0 "$bench" compare --filter sum --base "$bench" --head "$tmp/bench-head" \
    --warmup 0 --repeats 2 --json
jq -e --arg base "$bench" --arg head "$tmp/bench-head" '
    .ok and .base == $base and .head == $head and (.results | length) == 2 and
    all(.results[];
        .base_ns.count == 2 and .head_ns.count == 2 and
        all(.observations[]; .included and .sample.error == ""))
' "$tmp/report"

expect 1 "$bench" --filter sum/32 --base "$probe" --warmup 0 --repeats 1 --json
jq -e '
    (.ok | not) and (.results | length) == 1 and .results[0].id == "math/sum/32" and
    (.results[0].observations[0].sample.error | contains("fixture"))
' "$tmp/report"

# Managed HTTP pairs replace the server executable argv[0].
ln -s "$web" "$tmp/web-head"
expect 0 "$bench" compare --filter http/ok --base "$web" --head "$tmp/web-head" \
    --warmup 0 --repeats 2 --json
jq -e --arg base "$web" --arg head "$tmp/web-head" '
    .ok and .base == $base and .head == $head and (.results | length) == 1 and
    .results[0].base_ns.count == 2 and .results[0].head_ns.count == 2 and
    all(.results[0].observations[];
        .sample.error == "" and .sample.errors == 0 and .sample.startup_ns > 0)
' "$tmp/report"

# Failure probes run from a temporary working directory so pid files stay out
# of the repository. Managed failure servers use absolute --base paths.
expect 1 probe_run --filter fail/ --warmup 0 --repeats 1 --timeout-ms 400 --json
jq -e '
    (.ok | not) and
    (.results | map(.id)) == ["fail/status", "fail/output", "fail/hang"] and
    ([.results[].failed_samples] == [0, 1, 1]) and
    .results[0].observations[0].sample.error == "" and
    (.results[1].observations[0].sample.error | contains("stdout")) and
    (.results[2].observations[0].sample.error | contains("timed out"))
' "$tmp/report"

hang_leader=$(cat "$tmp/hang.pid")
hang_child=$(cat "$tmp/hang-child.pid")
if kill -0 "$hang_leader" 2>/dev/null || kill -0 "$hang_child" 2>/dev/null; then
    echo "timeout left an owned process alive" >&2
    exit 1
fi

(cd "$tmp" && exec "$probe" --filter cancel --warmup 0 --repeats 8 \
    --timeout-ms 500 --json) >"$tmp/cancel.json" 2>"$tmp/cancel.err" &
runner=$!
n=0
while [ "$n" -lt 100 ]; do
    if [ -s "$tmp/active.pid" ]; then break; fi
    sleep 0.03
    n=$((n + 1))
done
if [ ! -s "$tmp/active.pid" ]; then
    echo "cancel probe never wrote its pid file" >&2
    cat "$tmp/cancel.err" >&2
    exit 1
fi
kill -TERM "$runner"
code=0
wait "$runner" || code=$?
runner=
if [ "$code" != 1 ]; then
    cat "$tmp/cancel.json" "$tmp/cancel.err" >&2
    echo "expected cancelled exit 1, got $code" >&2
    exit 1
fi
jq -e '
    (.ok | not) and .error == "cancelled" and
    (.results | length) == 1 and (.results[0].observations | length) == 1 and
    (.results[0].observations[0].sample.error | contains("cancelled"))
' "$tmp/cancel.json"
active=$(cat "$tmp/active.pid")
if kill -0 "$active" 2>/dev/null; then
    echo "cancellation left the active child alive" >&2
    exit 1
fi

expect 1 probe_run --filter http/wrong --base "$web" --warmup 0 --repeats 2 --json
jq -e '
    (.ok | not) and (.results | length) == 1 and .results[0].id == "http/wrong" and
    .results[0].failed_samples == 2 and
    all(.results[0].observations[];
        .sample.errors == 100 and .correct_per_second == 0 and (.sample.error | length) > 0)
' "$tmp/report"

expect 1 probe_run --filter http/slow --base "$web" --warmup 0 --repeats 1 \
    --timeout-ms 250 --json
jq -e '
    (.ok | not) and
    (.results[0].observations[0].sample.error | contains("timeout"))
' "$tmp/report"

# External services are not stopped, report unavailable server metrics and
# replace their authority when --base names another host:port.
"$web" 18081 >"$tmp/web-ok.log" 2>&1 &
server=$!
expect 0 probe_run --filter http/external --warmup 0 --repeats 2 --json
jq -e '
    .ok and (.results | length) == 1 and .results[0].id == "http/external" and
    (.results[0].scope | contains("external")) and
    all(.results[0].observations[];
        .sample.cpu_us == -1 and .sample.peak_bytes == -1 and .sample.startup_ns == 0 and
        .sample.client_cpu_us >= 0 and .sample.client_peak_bytes > 0 and
        .sample.operations == 100 and .sample.errors == 0 and .correct_per_second > 0)
' "$tmp/report"
if ! kill -0 "$server" 2>/dev/null; then
    echo "external server was stopped by the runner" >&2
    exit 1
fi
kill "$server" 2>/dev/null || :
wait "$server" 2>/dev/null || :
server=

"$web" 18081 bad 200 >"$tmp/web-bad.log" 2>&1 &
server=$!
"$web" 18082 ok 200 >"$tmp/web-other.log" 2>&1 &
other=$!
expect 0 probe_run --filter http/external --base 127.0.0.1:18082 \
    --warmup 0 --repeats 1 --json
jq -e --arg base "127.0.0.1:18082" '
    .ok and .base == $base and .results[0].id == "http/external" and
    all(.results[0].observations[]; .sample.errors == 0)
' "$tmp/report"
if ! kill -0 "$server" 2>/dev/null || ! kill -0 "$other" 2>/dev/null; then
    echo "external servers must remain alive" >&2
    exit 1
fi
kill "$other" 2>/dev/null || :
wait "$other" 2>/dev/null || :
other=

expect 1 probe_run --filter http/occupied --base "$web" --warmup 0 --repeats 1 --json
jq -e '
    (.ok | not) and .results[0].failed_samples == 1 and
    (.results[0].observations[0].sample.error | contains("occupied"))
' "$tmp/report"
if ! kill -0 "$server" 2>/dev/null; then
    echo "occupied-port failure stopped the external server" >&2
    exit 1
fi
kill "$server" 2>/dev/null || :
wait "$server" 2>/dev/null || :
server=

# Both comparison sides must reuse their own warmed sockets and validate the
# rotating binary/text inputs. No warmup time or latency enters the load.
"$web" --persistent 18081 >"$tmp/persistent.log" 2>&1 &
server=$!
"$web" --persistent 18082 >"$tmp/persistent-other.log" 2>&1 &
other=$!
expect 0 probe_run compare --filter persistent/reuse --base 127.0.0.1:18081 --head 127.0.0.1:18082 \
    --base-pid "$server" --head-pid "$other" --warmup 0 --repeats 2 --json
jq -e '.ok and (.results | length) == 2 and all(.results[];
    .keep_alive and .warmup_requests == 16 and (.observations | length) == 4 and
    all(.observations[]; .included and .sample.operations == 32 and
        .sample.connections == 0 and .sample.reused_requests == 32 and (.sample.latency_ns | length) == 32))' "$tmp/report"
if [ "$(uname -s)" = Darwin ]; then
    jq -e --argjson base "$server" --argjson head "$other" '
      all(.results[].observations[]; .sample.cpu_us == -1 and .sample.peak_bytes == -1 and
        .sample.listener.pid == (if .side == "base" then $base else $head end) and
        .sample.listener.cpu_us >= 0 and .sample.listener.rss_before_bytes > 0 and
        .sample.listener.rss_after_bytes > 0)' "$tmp/report"
elif [ "$(uname -s)" = Linux ]; then
    jq -e 'all(.results[].observations[];
      .sample.listener == null and .sample.cpu_us == -1 and .sample.peak_bytes == -1)' "$tmp/report"
fi
# A known process listening on a different port must never get the attribution.
expect 0 probe_run --filter persistent/scenario --warmup 0 --repeats 1 --json
jq -e '.ok and (.results[0].observations[0] |
    .sample.reused_requests == 5 and .sample.latency_histogram.count == 6 and
    .sample.ttfb_histogram.count == 6 and .ttfb_p95_ns > 0 and .ttfb_p95_ns <= .p95_ns)' "$tmp/report"
printf '[{"id":"persistent/scenario","max_p95_ns":1,"min_correct_per_second":0}]' >"$tmp/budget.json"
expect 1 probe_run --filter persistent/scenario --budgets "$tmp/budget.json" --repeats 1 --json
jq -e '(.ok | not) and .results[0].failed_samples == 0 and (.gate_errors[0] | contains("p95"))' "$tmp/report"
expect 2 probe_run --filter persistent/large --budgets "$tmp/budget.json" 2>"$tmp/err"
expect 0 probe_run --filter persistent/scenario --base 127.0.0.1:18081 --save-baseline "$tmp/http.json" --json
expect 1 probe_run --filter persistent/scenario --base 127.0.0.1:18082 --baseline "$tmp/http.json" --json
jq -e '(.ok | not) and (.gate_errors[0] | contains("baseline mismatch"))' "$tmp/report"
printf '[{"id":"persistent/scenario","max_p95_ns":0,"min_correct_per_second":10000000000}]' >"$tmp/budget.json"
expect 1 probe_run --filter persistent/scenario --budgets "$tmp/budget.json" --repeats 1 --junit
grep -q '<failure' "$tmp/report"
expect 0 probe_run --filter persistent/scenario --repeats 1 --markdown
grep -q 'TTFB p95' "$tmp/report"
expect 0 probe_run --filter persistent/fresh --base-pid "$other" --warmup 0 --repeats 1 --json
jq -e '.ok and .results[0].observations[0].sample.listener == null' "$tmp/report"
expect 2 "$bench" check --filter io/http --base-pid "$server" 2>"$tmp/err"
grep -q 'require external HTTP' "$tmp/err"
expect 0 probe_run --filter persistent/large --warmup 0 --repeats 1 --timeout-ms 15000 --json
jq -e '.ok and (.results[0].observations[0].sample |
    .operations == 16 and .connections == 8 and .reused_requests == 8)' "$tmp/report"
for id in close fresh; do
    expect 0 probe_run --filter "persistent/$id" --warmup 0 --repeats 1 --json
    jq -e '.ok and (.results[0].observations[0].sample |
        .operations == 4 and .connections == 4 and .reused_requests == 0)' "$tmp/report"
done
for id in wrongmime truncated badchunk warmfail; do
    case $id in
        wrongmime) msg=Content-Type ;;
        truncated) msg=incomplete ;;
        badchunk) msg='chunk size' ;;
        warmfail) msg='warmup failed' ;;
    esac
    expect 1 probe_run --filter "persistent/$id" --warmup 0 --repeats 1 --json
    jq -e --arg msg "$msg" '(.ok | not) and .results[0].excluded_rounds == 1 and
        (.results[0].observations[0].sample | .operations == 0 and (.error | contains($msg)))' "$tmp/report"
done
kill "$server" "$other"
wait "$server" 2>/dev/null || :
wait "$other" 2>/dev/null || :
server=
other=

# The fixture must reject a callback returning the wrong type at compile time.
sh "$root/tests/typecheck.sh"
