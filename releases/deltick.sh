#!/bin/sh
# Run from the repository root with full history and tags.
set -eu
export LC_ALL=C
die() { echo "$*" >&2; exit 1; }

manifest=lib/package.blood
report=lib/src/report.blood
log=CHANGELOG.md
base=HEAD
case ${1:-} in
    preview) ;;
    stage) [ -n "${2:-}" ] || die 'Supply a new staging directory' ;;
    verify) base=HEAD^1 ;;
    *) die 'Usage: sh releases/deltick.sh preview | stage DIR | verify vX.Y.Z' ;;
esac
[ "$(git rev-parse --is-shallow-repository)" = false ] || die 'Fetch full history first'
tmp=$(mktemp -d "${TMPDIR:-/tmp}/deltick-release.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
git show "$base:$manifest" > "$tmp/package"
git show "$base:$report" > "$tmp/report"
grep -Fxq '    name: "deltick"' "$tmp/package" || die 'Unexpected library manifest'
version=$(sed -n 's/^    version: "\([0-9.]*\)"$/\1/p' "$tmp/package")

skip() {
    [ "$1" != verify ] || die 'No matching release proposal'
    echo 'No release pending.'
    exit 0
}

if git cat-file -e "$base:$log" 2>/dev/null; then
    git show "$base:$log" > "$tmp/previous"
    [ "$(head -1 "$tmp/previous")" = "## v$version" ] || die 'Changelog and manifest disagree'
    tag=v$version
    if ! git show-ref --verify --quiet "refs/tags/$tag"; then
        echo "Waiting for publication of $tag."
        skip "$1"
    fi
    git merge-base --is-ancestor "refs/tags/$tag" "$base" || die 'Version tag outside main history'
    range=refs/tags/$tag..$base
    git log --first-parent --format='%s' "$range" > "$tmp/messages"
    git log --first-parent --format='%b' "$range" > "$tmp/bodies"
    sed -n '/^BREAKING[ -]CHANGE: /p' "$tmp/bodies" >> "$tmp/messages"
    bump=$(awk '
        /^[a-z]+(\([^)]+\))?!: / || /^BREAKING[ -]CHANGE: / { major=1 }
        /^feat(\([^)]+\))?: / { minor=1 }
        /^(fix|perf)(\([^)]+\))?: / { patch=1 }
        END { print major ? "major" : minor ? "minor" : patch ? "patch" : "none" }
    ' "$tmp/messages")
    [ "$bump" != none ] || skip "$1"
    next=$(echo "$version" | awk -F. -v bump="$bump" '
        !/^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$/ { exit 1 }
        bump=="major" && $1>0 { print $1+1 ".0.0"; exit }
        bump!="patch" { print $1 "." $2+1 ".0"; exit }
        { print $1 "." $2 "." $3+1 }
    ')
else
    range=$base
    : > "$tmp/previous"
    next=0.1.0
    [ "${version:-$next}" = "$next" ] || die 'Unexpected initial version'
fi

mkdir -p "$tmp/tree/lib/src"
sed -e '/^    version:/d' -e "/^    name:/a\\
    version: \"$next\"
" "$tmp/package" > "$tmp/tree/$manifest"
grep -Fxq "priv const TOOL: str = \"deltick/${version:-$next}\"" "$tmp/report" ||
    die 'Report and manifest versions disagree'
sed "s|^priv const TOOL: .*|priv const TOOL: str = \"deltick/$next\"|" "$tmp/report" > "$tmp/tree/$report"
{
    printf '## v%s\n\n' "$next"
    git log --first-parent --format='- %s (%H)' "$range"
    if [ -s "$tmp/previous" ]; then
        printf '\n'
        cat "$tmp/previous"
    fi
} > "$tmp/tree/$log"
case $1 in
    preview) cat "$tmp/tree/$log" ;;
    stage)
        mkdir "$2"
        cp -R "$tmp/tree/." "$2/"
        echo "Staged v$next"
        ;;
    verify)
        [ "${2:-}" = "v$next" ] || die "Expected v$next"
        git diff --exit-code "$base" HEAD -- . ":!$manifest" ":!$report" ":!$log" ||
            die 'Release commit contains unrelated changes'
        for path in "$manifest" "$report" "$log"; do
            git show "HEAD:$path" > "$tmp/actual"
            cmp "$tmp/tree/$path" "$tmp/actual" || die "Unexpected release content: $path"
        done
        ;;
esac
