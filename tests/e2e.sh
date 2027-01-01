#!/bin/sh
# Run from the repository root with the CLI and examples built under out/.
set -eu
bench=${BENCH:-./out/bench}
sums=${SUMS:-./out/sums}
web=${WEB_SERVER:-./out/web_server}
tmp=$(mktemp -d "$PWD/out/test.XXXXXXXX")
server=
cleanup() {
    if [ -n "$server" ]; then
        kill "$server" 2>/dev/null || :
        wait "$server" 2>/dev/null || :
    fi
    rm -rf "$tmp"
}
trap cleanup EXIT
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

expect 0 "$bench" check examples/command.json
expect 0 "$bench" run examples/command.json --json
jq -e '.ok and .results[0].base_ns.count == 6 and
    (.results[0].observations[0] | .warmup and (.included | not))' "$tmp/report"
printf '%s\n' '{"cases":[{"id":"bad","kind":"command","argv":["/bin/echo"],"stdouut":"x"}]}' >"$tmp/bad"
expect 2 "$bench" check "$tmp/bad"

ln -s /bin/echo "$tmp/a"
ln -s /bin/echo "$tmp/b"
expect 0 "$bench" run examples/compare.json --base "$tmp/a" --head "$tmp/b" --base-rev a --head-rev b --build release --json
jq -e '.ok and .build == "release" and .base_rev == "a" and .head_rev == "b" and (.results[0] | .comparison != null and
    ([.observations[] | select(.included) | .side][0:4] == ["base","head","head","base"]))' "$tmp/report"
expect 1 "$bench" run examples/compare.json --base "$tmp/a" --head /usr/bin/false --json
jq -e '(.ok | not) and (.results[0] | .excluded_rounds == 6 and
    .comparison == null and all(.observations[]; .included == false))' "$tmp/report"

cat >"$tmp/fail" <<EOF
{"warmup":0,"repeats":1,"timeout_ms":400,"cases":[
  {"id":"status","kind":"command","argv":["/bin/sh","-c","exit 17"],"status":17},
  {"id":"output","kind":"command","argv":["/bin/echo","wrong"],"stdout":"right"},
  {"id":"hang","kind":"command","argv":["/bin/sh","-c","sleep 60 & echo \u0024! > '$tmp/child'; wait"]}
]}
EOF
expect 1 "$bench" run "$tmp/fail" --json
jq -e '[.results[].failed_samples] == [0,1,1]' "$tmp/report"
child=$(cat "$tmp/child")
if kill -0 "$child" 2>/dev/null; then
    echo "timeout left child $child alive" >&2
    exit 1
fi

jq --arg sums "$sums" '(.cases[].argv[0])=$sums' examples/native.json >"$tmp/native"
expect 0 "$bench" run "$tmp/native" --json
jq -e '.ok and all(.results[]; .operations_per_sample > 1 and
    .observations[0].sample.operations == .operations_per_sample and
    .observations[0].sample.heap_allocs != null and .observations[0].sample.peak_bytes > 0)' "$tmp/report"
jq -e '.results[] | select(.id == "copy/32") | all(.observations[].sample;
    .heap_allocs >= .operations and .heap_bytes >= (.operations * 32 * 8))' "$tmp/report"
jq '.cases[0].fixture="stale" | .repeats=1 | .warmup=0' "$tmp/native" >"$tmp/stale"
expect 1 "$bench" run "$tmp/stale" --json
jq -e '.results[0].observations[0].sample.error | contains("fixture")' "$tmp/report"

ln -s "$PWD/$sums" "$tmp/sums"
jq '(.cases[].argv[0])="{target}" | .repeats=2' examples/native.json >"$tmp/paired"
expect 0 "$bench" run "$tmp/paired" --base "$sums" --head "$tmp/sums" --json
jq -e '.ok and all(.results[]; .head_ns.count == 2 and .base_ns.count == 2)' "$tmp/report"

cat >"$tmp/cancel" <<EOF
{"warmup":0,"repeats":8,"timeout_ms":500,"cases":[
  {"id":"cancel","kind":"command","argv":["/bin/sh","-c","echo \u0024\u0024 > '$tmp/active'; exec sleep 15"]}
]}
EOF
"$bench" run "$tmp/cancel" --json >"$tmp/cancelled" &
runner=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do
    if [ -s "$tmp/active" ]; then break; fi
    sleep 0.03
done
kill -TERM "$runner"
code=0
wait "$runner" || code=$?
test "$code" = 1
jq -e '.error == "cancelled" and (.results[0].observations | length) == 1' "$tmp/cancelled"
active=$(cat "$tmp/active")
if kill -0 "$active" 2>/dev/null; then exit 1; fi

# Give each test run a loopback port and keep the external fixture under this
# script's control. Rebinding after each managed run also checks cleanup.
port=$((20000 + $$ % 10000))
jq --arg port "$port" --arg server "$web" '.cases[0].argv=[$server,$port] |
    .cases[0].url=("http://127.0.0.1:"+$port+"/ok") |
    .repeats=2 | .warmup=0' examples/http.json >"$tmp/web"
expect 0 "$bench" run "$tmp/web" --json
jq -e '.ok and all(.results[0].observations[];
    .sample.startup_ns > 0 and .sample.operations == 100 and .sample.errors == 0 and
    .sample.cpu_us >= 0 and .sample.peak_bytes > 0 and
    .sample.client_cpu_us >= 0 and .sample.client_peak_bytes > 0 and
    .correct_per_second > 0 and .p50_ns <= .p95_ns and .p95_ns <= .p99_ns)' "$tmp/report"
ln -s "$PWD/$web" "$tmp/web-link"
jq '.cases[0].argv[0]="{target}"' "$tmp/web" >"$tmp/web-pair"
expect 0 "$bench" run "$tmp/web-pair" --base "$web" --head "$tmp/web-link" --json
jq -e '.ok and .results[0].head_ns.count == 2 and .results[0].base_ns.count == 2' "$tmp/report"
jq '.cases[0].body="wrong"' "$tmp/web" >"$tmp/wrong"
expect 1 "$bench" run "$tmp/wrong" --json
jq -e 'all(.results[0].observations[]; .sample.errors == 100 and .correct_per_second == 0)' "$tmp/report"
jq '.cases[0].argv += ["ok","200","2000"] | .timeout_ms=250 | .repeats=1' "$tmp/web" >"$tmp/slow"
expect 1 "$bench" run "$tmp/slow" --json
jq -e '.results[0].observations[0].sample.error | contains("timeout")' "$tmp/report"
"$web" "$port" &
server=$!
jq 'del(.cases[0].argv)' "$tmp/web" >"$tmp/external"
expect 0 "$bench" run "$tmp/external" --json
kill -0 "$server"
jq -e '.ok and all(.results[0].observations[];
    .sample.cpu_us == -1 and .sample.peak_bytes == -1 and .sample.startup_ns == 0 and
    .sample.client_cpu_us >= 0 and .sample.client_peak_bytes > 0)' "$tmp/report"
expect 1 "$bench" run "$tmp/web" --json
jq -e '.results[0].observations[0].sample.error | contains("occupied")' "$tmp/report"
kill -0 "$server"
