#!/bin/sh
# Test the shared commit policy, the local commit-msg hook and release parsing.
# Uses disposable Git repositories and an isolated global Git configuration.
set -eu
export LC_ALL=C
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/deltick-commits.XXXXXXXX")
trap 'rm -rf "$tmp"' 0
trap 'exit 130' INT TERM
die() { printf 'commits tests: %s\n' "$*" >&2; exit 1; }
[ -x "$root/node_modules/.bin/commitlint" ] ||
    die 'Install developer dependencies first with pnpm install --frozen-lockfile'
: > "$tmp/global.gitconfig"
GIT_CONFIG_GLOBAL=$tmp/global.gitconfig
GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM
export GIT_TERMINAL_PROMPT=0
validator=$root/scripts/commits.sh

repeat() {
    n=$1
    out=
    while [ "$n" -gt 0 ]; do
        out="${out}x"
        n=$((n - 1))
    done
    printf '%s' "$out"
}

check_message() {
    want=$1
    label=$2
    message=$3
    got=0
    printf '%s\n' "$message" | sh "$validator" message - >"$tmp/out" 2>"$tmp/err" || got=$?
    if [ "$got" -ne 0 ] && [ "$want" = ok ]; then
        cat "$tmp/out" "$tmp/err" >&2
        die "valid message rejected: $label"
    fi
    if [ "$got" -eq 0 ] && [ "$want" = fail ]; then
        die "invalid message accepted: $label"
    fi
}

expect() {
    want=$1
    label=$2
    shift 2
    got=0
    "$@" >"$tmp/out" 2>"$tmp/err" || got=$?
    if [ "$want" = ok ] && [ "$got" -ne 0 ]; then
        cat "$tmp/out" "$tmp/err" >&2
        die "expected success: $label"
    fi
    if [ "$want" = fail ] && [ "$got" -eq 0 ]; then
        die "expected failure: $label"
    fi
}

check_message ok 'fix message' 'fix(runner): retain timeout'
check_message ok 'docs message' 'docs: clarify README'
check_message ok 'breaking bang' 'feat(api)!: replace report'
check_message ok 'breaking footer' 'refactor: rename option

BREAKING-CHANGE: migrate to choice'
check_message ok 'release title' 'chore(release): v0.2.0'
check_message ok 'squash title' 'feat(api)!: replace report (#12)'
check_message ok 'header at limit' "feat: $(repeat 94)"
check_message fail 'missing type' 'update picker'
check_message fail 'unknown type' 'other(ui): change'
check_message fail 'merge commit' "Merge branch 'main'"
check_message fail 'bare version' 'v1.0.0'
check_message fail 'empty subject' 'fix: '
check_message fail 'uppercase type' 'FEAT: uppercase'
check_message fail 'sentence subject' 'fix(scope): Some message'
check_message fail 'full stop subject' 'fix: add timeout.'
check_message fail 'header over limit' "feat: $(repeat 95)"
check_message fail 'squash suffix overflow' "feat: $(repeat 89) (#12)"
check_message fail 'body line over limit' "fix: short

$(repeat 101)"

expect ok 'plain title' sh "$validator" title 'fix(runner): retain timeout'
expect ok 'squash title at limit' sh "$validator" title "feat: $(repeat 88)" 12
expect ok 'release PR title' sh "$validator" title 'chore(release): v0.2.0' 43
expect fail 'bad PR title' sh "$validator" title \
    'docs/quickstart: docs: lead with a runnable Deltick suite' 2
expect fail 'PR title case' sh "$validator" title 'feat(runner): Add timeout' 12
expect fail 'title over raw limit' sh "$validator" title "feat: $(repeat 95)"
expect fail 'squash title over limit' sh "$validator" title "feat: $(repeat 89)" 12
expect fail 'invalid PR number' sh "$validator" title 'fix: message' abc
expect fail 'unknown mode' sh "$validator" unknown

copy_checkout() {
    dir=$1
    mkdir -p "$dir"
    git -C "$root" ls-files -co --exclude-standard > "$tmp/files"
    while IFS= read -r file; do
        [ -e "$root/$file" ] || continue
        mkdir -p "$dir/$(dirname "$file")"
        cp "$root/$file" "$dir/$file"
    done < "$tmp/files"
    (
        cd "$dir"
        git init -q
        git config user.name 'Deltick Test'
        git config user.email 'deltick-test@example.invalid'
        git config commit.gpgsign false
        git add -A
        git commit --no-verify -q -m 'chore: baseline'
    )
}

install_clone() {
    dir=$1
    (
        cd "$dir"
        pnpm install --frozen-lockfile --offline >"$tmp/install.out" 2>&1 || {
            cat "$tmp/install.out" >&2
            die "fresh clone install failed in $dir"
        }
    )
}

# Fresh checkout: prepare installs the committed Vite+ dispatcher and the real
# pre-commit and commit-msg hooks run through Vite+ and commitlint.
fresh=$tmp/fresh
copy_checkout "$fresh"
install_clone "$fresh"
(
    cd "$fresh"
    test "$(git config --local --get core.hooksPath)" = .vite-hooks/_
    test -x .vite-hooks/_/pre-commit
    test -x .vite-hooks/_/commit-msg
    test -z "$(git status --porcelain)"
    base=$(git rev-parse HEAD)

    printf 'one\n' > first.txt
    git add first.txt
    git commit -q -m 'fix(commits): accept a valid message' >"$tmp/git.out" 2>&1 || {
        cat "$tmp/git.out" >&2
        die 'pre-commit rejected an unrelated staged file'
    }
    test "$(git rev-parse HEAD)" != "$base"

    before=$(git rev-parse HEAD)
    printf 'two\n' > second.txt
    git add second.txt
    got=0
    git commit -q -m 'update checks' >"$tmp/git.out" 2>&1 || got=$?
    test "$got" -ne 0 || die 'commit-msg hook accepted an invalid message'
    test "$(git rev-parse HEAD)" = "$before" || die 'invalid commit was created'
    grep -q 'commitlint' "$tmp/git.out" || {
        cat "$tmp/git.out" >&2
        die 'hook rejection did not come from commitlint'
    }
    git reset -q HEAD second.txt
    rm -f second.txt

    git commit --allow-empty -q -m 'chore(release): v0.2.0' >"$tmp/git.out" 2>&1
    git commit --allow-empty -q -m 'feat(api)!: replace runner (#12)' \
        -m 'BREAKING CHANGE: use the new runner' >"$tmp/git.out" 2>&1
    git commit --allow-empty -q -m "feat: $(repeat 88) (#12)" >"$tmp/git.out" 2>&1
    got=0
    git commit --allow-empty -q -m "feat: $(repeat 89) (#12)" >"$tmp/git.out" 2>&1 || got=$?
    test "$got" -ne 0 || die 'hook accepted a squash title over the header limit'
    got=0
    git commit --allow-empty -q -m 'Release v0.9.0' >"$tmp/git.out" 2>&1 || got=$?
    test "$got" -ne 0 || die 'hook accepted an invalid release message'

    # Pre-commit formats and lints only staged supported files. A partially
    # staged edit keeps its unstaged hunk, unrelated files stay untouched and
    # Blood files are committed as written.
    sample=format-sample.mjs
    {
        i=1
        while [ "$i" -le 10 ]; do
            printf 'export const value%s = "line%s";\n' "$i" "$i"
            i=$((i + 1))
        done
    } > "$sample"
    git add "$sample"
    git commit --no-verify -q -m 'chore: add formatting fixture'
    {
        printf "export const value1 = 'staged';\n"
        i=2
        while [ "$i" -le 10 ]; do
            printf 'export const value%s = "line%s";\n' "$i" "$i"
            i=$((i + 1))
        done
    } > "$sample"
    git add "$sample"
    {
        printf "export const value1 = 'staged';\n"
        i=2
        while [ "$i" -lt 10 ]; do
            printf 'export const value%s = "line%s";\n' "$i" "$i"
            i=$((i + 1))
        done
        printf "export const value10 = 'unstaged';\n"
    } > "$sample"
    printf "export const other = 'other';\n" > other.mjs
    printf 'fn main() {\n}\n' > sample.blood
    git add sample.blood
    git commit -q -m 'feat(tooling): format only staged changes' >"$tmp/git.out" 2>&1 || {
        cat "$tmp/git.out" >&2
        die 'pre-commit failed on partially staged changes'
    }
    git show "HEAD:$sample" > "$tmp/committed.mjs"
    grep -Fxq 'export const value1 = "staged";' "$tmp/committed.mjs" ||
        die 'staged JavaScript was not formatted with double quotes'
    grep -Fxq 'export const value10 = "line10";' "$tmp/committed.mjs" ||
        die 'staged snapshot was not committed'
    git show HEAD:sample.blood > "$tmp/committed.blood"
    printf 'fn main() {\n}\n' > "$tmp/want.blood"
    cmp "$tmp/committed.blood" "$tmp/want.blood" ||
        die 'Blood file was changed by the staged hook'
    got=0
    git cat-file -e HEAD:other.mjs 2>/dev/null || got=$?
    test "$got" -ne 0 || die 'unrelated unstaged file was committed'
    grep -Fxq "export const value10 = 'unstaged';" "$sample" ||
        die 'unstaged hunk was not preserved in the working tree'
    grep -Fxq "export const other = 'other';" other.mjs ||
        die 'unrelated unstaged file was modified'
    test -z "$(git diff --cached --name-only)" ||
        die 'staging was not cleared after commit'
    test "$(git diff --name-only)" = "$sample" ||
        die 'unexpected unstaged files after commit'
    test "$(git ls-files --others --exclude-standard)" = other.mjs ||
        die 'unexpected untracked files after commit'
    valid=$(git rev-parse HEAD)

    sh scripts/commits.sh range "$base" "$valid" >/dev/null 2>"$tmp/err" || {
        cat "$tmp/err" >&2
        die 'valid commit range was rejected'
    }
    sh scripts/commits.sh title 'feat(api)!: replace runner' 12 >/dev/null 2>"$tmp/err" || {
        cat "$tmp/err" >&2
        die 'valid PR title was rejected'
    }
    sh scripts/commits.sh title 'chore(release): v0.2.0' 43 >/dev/null 2>"$tmp/err" || {
        cat "$tmp/err" >&2
        die 'release PR title was rejected'
    }
    got=0
    sh scripts/commits.sh title 'update checks' 44 >/dev/null 2>"$tmp/err" || got=$?
    test "$got" -ne 0 || die 'invalid PR title was accepted'
    got=0
    sh scripts/commits.sh title "feat: $(repeat 89)" 12 >/dev/null 2>"$tmp/err" || got=$?
    test "$got" -ne 0 || die 'overlong squash title was accepted'

    git commit --allow-empty --no-verify -q -m 'bad commit message'
    got=0
    sh scripts/commits.sh range "$base" HEAD >/dev/null 2>"$tmp/err" || got=$?
    test "$got" -ne 0 || die 'invalid commit range was accepted'
    git reset -q --hard "$valid"

    # Release automation reads first-parent conventional squash subjects with
    # GitHub's numeric suffix and computes the next version.
    git tag v0.1.0 "$base"
    sh releases/deltick.sh preview >"$tmp/preview" 2>"$tmp/err" || {
        cat "$tmp/err" >&2
        die 'release preview failed'
    }
    test "$(sed -n '1p' "$tmp/preview")" = '## v0.2.0' || {
        cat "$tmp/preview" >&2
        die 'release preview did not bump to v0.2.0'
    }
    grep -q 'feat(api)!: replace runner (#12)' "$tmp/preview" ||
        die 'release preview omitted the breaking squash title'
)

# Existing hooks: prepare must keep a custom hooks directory and its hook.
preserved=$tmp/preserved
copy_checkout "$preserved"
(
    cd "$preserved"
    git config --local core.hooksPath custom-hooks
    mkdir custom-hooks
    cat > custom-hooks/commit-msg <<'EOF'
#!/bin/sh
printf 'custom\n' > "$(git rev-parse --git-dir)/custom-hook-ran"
EOF
    chmod +x custom-hooks/commit-msg
    cp custom-hooks/commit-msg "$tmp/custom-commit-msg"
)
install_clone "$preserved"
(
    cd "$preserved"
    test "$(git config --local --get core.hooksPath)" = custom-hooks ||
        die 'existing core.hooksPath was replaced'
    cmp custom-hooks/commit-msg "$tmp/custom-commit-msg" ||
        die 'existing commit-msg hook was modified'
    git commit --allow-empty -q -m 'Update files'
    test -f "$(git rev-parse --git-dir)/custom-hook-ran" ||
        die 'existing commit-msg hook did not run'
)

test ! -s "$tmp/global.gitconfig" || die 'global Git configuration was modified'
echo 'ok conventional commits, commit-msg hook, release and preserved hooks'
