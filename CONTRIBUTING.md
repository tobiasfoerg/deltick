# Contributing

Building and using Deltick requires [Blood 0.0.30](README.md#quickstart) and
the native tools documented there. Node, pnpm and Vite+ are developer-only
tools for the commit hook and policy checks. Do not install them as runtime or
Blood build dependencies, and do not use Bun for this repository.

## Set up a clone

From the repository root of a fresh clone, with pnpm 10.34.7 available:

```sh
pnpm install --frozen-lockfile
git config --local --show-origin --get core.hooksPath
pnpm exec vp hooks status
```

`pnpm install` runs the `prepare` script (`vp config --no-agent`). It installs
the generated Vite+ hook dispatcher under `.vite-hooks/_` and sets the local
`core.hooksPath` only for this clone. It does not change global Git
configuration and does not create or change project hooks. The committed
`.vite-hooks/commit-msg` runs `pnpm exec commitlint --edit "$1"` with the
shared configuration in `package.json`. The committed
`.vite-hooks/pre-commit` runs `pnpm exec vp staged --hide-partially-staged`,
using the `staged` rules in `vite.config.ts`. It formats and lints staged
JS/TS/JSON files and re-stages only those formatted staged changes; partially
staged unstaged hunks and unrelated working-tree edits are preserved, and
Blood, Markdown and lockfiles are not reformatted.

An unset local `core.hooksPath` is normal. Before enabling hooks, check
`git config --show-origin --get core.hooksPath` and any existing hooks in
`.git/hooks` or your configured hooks directory. If another hooks directory is
active, Vite+ preserves it and skips its dispatcher. Do not replace existing
hooks blindly: add `pnpm exec commitlint --edit "$1"` to the existing
`commit-msg` hook and `pnpm exec vp staged --hide-partially-staged` to the
existing `pre-commit` hook (or merge the hook bodies into them) so existing
checks keep running. `pnpm exec vp hooks enable` can switch this clone when no
other hooks need preserving. Use `--ignore-scripts` only for a temporary or CI
install where hooks are deliberately not installed.

The Vite+ dispatcher is optional for normal Blood work:

```sh
blood check --offline
blood lint --offline
blood test --offline --engine native --dev
blood test --offline --engine native --release
```

## Commits and pull requests

Use [Conventional Commits](https://www.conventionalcommits.org/) for every
commit, pull request title and final squash title. Both local hooks and CI
use commitlint with `@commitlint/config-conventional`, with default ignores
disabled so merge commits and bare version subjects are rejected. Types:
`build`, `chore`, `ci`, `docs`, `feat`, `fix`, `perf`, `refactor`, `revert`,
`style`, `test`.

The subject is `type(optional-scope)!: description`. Use a lowercase scope,
a lowercase initial subject, no trailing full stop and a header of at most
100 characters. `!` and `BREAKING CHANGE:` or `BREAKING-CHANGE:` footers mark
breaking changes; separate a body or footer from the header with a blank line.
Body and footer line lengths are not limited, matching the previous Bloods
configuration. For example:

```text
feat(runner)!: replace timeout reporting

BREAKING CHANGE: timeout_ms now reports the last completed sample.
```

The PR title must be the conventional subject without a manual PR-number
suffix. GitHub squash merges append ` (#NUMBER)` automatically, so the final
squash title must also fit the 100-character header limit:

```text
feat(runner)!: replace timeout reporting (#42)
```

Release PRs from `.github/workflows/release-pr.yml` use
`chore(release): vX.Y.Z` and are valid titles and commits. Release automation
in `releases/deltick.sh` reads conventional first-parent squash subjects on
`main` to choose the next version; use `!` or a `BREAKING CHANGE:` footer in
the PR body when a change is breaking.

Check local commits and titles against the same rules CI runs:

```sh
sh scripts/commits.sh message .git/COMMIT_EDITMSG
sh scripts/commits.sh range origin/main HEAD
sh scripts/commits.sh title 'feat(runner): retain timeout' 42
```

Install the developer dependencies first with `pnpm install --frozen-lockfile`.
The script only wraps `pnpm exec commitlint`; it adds no runtime dependency to
Deltick. To run commitlint directly on one message:

```sh
printf '%s\n' 'fix(runner): retain timeout' | pnpm exec commitlint
```

The [Conventional commits workflow](.github/workflows/conventional-commits.yml)
checks every PR commit, the PR title and the resulting `title (#NUMBER)` squash
title on open, reopen, new commits, title edits and ready-for-review. Draft PRs
are checked as well; title edits rerun the check.

## Formatting, lint and tests

The shared Vite+ configuration is `vite.config.ts`. `fmt.singleQuote` is
explicitly `false`, so Oxfmt writes double quotes and semicolons. The `fmt`
and `lint` ignore patterns exclude Blood sources, Markdown, `package.lock`,
`pnpm-lock.yaml` and the existing `checks.yml` workflow; do not format Blood
with the JavaScript formatter. The `staged` block covers JS/TS and JSON files,
and Vitest discovers `tests/**/*.test.mjs`.

```sh
pnpm exec vp fmt
pnpm exec vp fmt --check
pnpm exec vp lint
pnpm exec vp test run
```

These commands are developer-only; normal Blood builds and Deltick users need
no Node or pnpm. The [Vite+ tooling workflow](.github/workflows/vite-tooling.yml)
runs full formatting, linting and Vitest on `main` and PRs. Keep `pnpm-lock.yaml`
and generated files out of unrelated diffs.

`sh tests/commits.sh` tests the shared validator, the real Git `pre-commit` and
`commit-msg` hooks through the Vite+ dispatcher in disposable repositories,
staged formatting and partial staging without unrelated edits, release-title
and release-preview compatibility, and preservation of existing custom hooks.
It uses isolated local Git configuration and does not touch global settings.
Run it after `pnpm install --frozen-lockfile`; keep `.vite-hooks/_` generated
files out of commits.
