#!/bin/sh
# Reject a measured callback that returns str where its fixture expects u64.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
blood=${BLOOD:-$root/.git/toolchain/blood}
if [ ! -x "$blood" ]; then blood=$(command -v blood); fi
tmp=$(mktemp -d "${TMPDIR:-/tmp}/blood-bench-types.XXXXXXXX")
cleanup() {
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# Copy only the source workspace needed for the intentionally invalid build.
mkdir -p "$tmp/work" "$tmp/home" "$tmp/cache" "$tmp/tmp"
(
    cd "$root"
    tar -cf - workspace.blood package.blood lib examples/suite fixtures/web_server tests/suite tests/wrong-type.blood.txt
) | (
    cd "$tmp/work"
    tar -xf -
)
cp "$tmp/work/tests/wrong-type.blood.txt" "$tmp/work/tests/suite/main.blood"
cd "$tmp/work"
HOME="$tmp/home" XDG_CACHE_HOME="$tmp/cache" TMPDIR="$tmp/tmp" \
    BLOOD_DB="$tmp/.blood" BLOOD_PKG_CACHE="$tmp/pkgs" \
    "$blood" check --offline >"$tmp/out" 2>&1 && status=0 || status=$?
if [ "$status" = 0 ]; then
    echo "wrong-type fixture unexpectedly passed type checking" >&2
    exit 1
fi
if ! grep -q "type_mismatch" "$tmp/out" || ! grep -q 'u64' "$tmp/out" || ! grep -q 'str' "$tmp/out"; then
    echo "wrong-type fixture failed for an unexpected reason" >&2
    cat "$tmp/out" >&2
    exit 1
fi
