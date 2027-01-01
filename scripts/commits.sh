#!/bin/sh
# Validate commit messages, ranges and pull request titles with the repository's
# commitlint configuration. Developer dependencies must be installed first.
set -eu
export LC_ALL=C
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
die() { printf 'commits: %s\n' "$*" >&2; exit 1; }
usage() {
    cat >&2 <<'EOF'
Usage:
  sh scripts/commits.sh message [FILE|-]
  sh scripts/commits.sh range BASE [HEAD]
  sh scripts/commits.sh title TITLE [PULL_REQUEST_NUMBER]
EOF
}
[ "$#" -ge 1 ] || { usage; exit 2; }
mode=$1
shift
cd "$root"
[ -x node_modules/.bin/commitlint ] ||
    die 'Install developer dependencies first with pnpm install --frozen-lockfile'
lint() { pnpm exec commitlint --color=false "$@"; }
lint_text() {
    label=$1
    text=$2
    if ! out=$(printf '%s\n' "$text" | lint 2>&1); then
        [ -z "$out" ] || printf '%s\n' "$out" >&2
        die "$label does not follow Conventional Commits"
    fi
}
validate_range() {
    base=$1
    head=$2
    git rev-parse --verify --quiet "${base}^{commit}" >/dev/null 2>&1 ||
        die "Unknown base commit: $base"
    git rev-parse --verify --quiet "${head}^{commit}" >/dev/null 2>&1 ||
        die "Unknown head commit: $head"
    count=$(git rev-list --count "$base..$head")
    [ "$count" -gt 0 ] || die "No commits in $base..$head"
    if ! lint --from "$base" --to "$head" --verbose; then
        die "Commits in $base..$head do not follow Conventional Commits"
    fi
}
validate_title() {
    title=$1
    number=${2:-}
    case $title in
        *'
'*) die 'Pull request title must be a single line' ;;
    esac
    lint_text 'Pull request title' "$title"
    if [ -n "$number" ]; then
        case $number in
            ''|*[!0-9]*) die "Invalid pull request number: $number" ;;
        esac
        lint_text 'Squash title' "$title (#$number)"
    fi
}
case $mode in
    message)
        [ "$#" -le 1 ] || { usage; exit 2; }
        if [ "$#" -eq 0 ] || [ "$1" = - ]; then
            text=$(cat)
        else
            [ -f "$1" ] || die "Message file not found: $1"
            text=$(cat "$1")
        fi
        lint_text 'Commit message' "$text"
        ;;
    range)
        [ "$#" -ge 1 ] && [ "$#" -le 2 ] || { usage; exit 2; }
        validate_range "$1" "${2:-HEAD}"
        ;;
    title)
        [ "$#" -ge 1 ] && [ "$#" -le 2 ] || { usage; exit 2; }
        validate_title "$1" "${2:-}"
        ;;
    *)
        usage
        exit 2
        ;;
esac
