# Deltick

## Commits

Use Conventional Commits for commits, pull request titles and the final squash
title. Follow [Contributing](CONTRIBUTING.md#commits-and-pull-requests). The
shared rules are the `commitlint` configuration in `package.json`; local hooks
and CI both run commitlint, so do not duplicate or relax the rules in one place.

Run `pnpm install --frozen-lockfile` in a fresh clone for the Vite+
`pre-commit` and `commit-msg` hooks. Preserve existing Git hook configuration.
Check commits with `sh scripts/commits.sh range origin/main HEAD` and PR titles
with `sh scripts/commits.sh title "TYPE: subject" NUMBER` (the number checks
the exact `TYPE: subject (#NUMBER)` squash title too). Run
`sh tests/commits.sh` when changing the policy, hooks or workflows.

The shared Vite+ configuration is `vite.config.ts`: `fmt.singleQuote` is
explicitly `false`, `lint` and `staged` cover supported JS/TS/JSON files, and
Vitest runs `tests/**/*.test.mjs`. Pre-commit runs `vp staged` with partially
staged files hidden so only staged changes are formatted and re-staged;
unrelated unstaged edits stay untouched. Do not format Blood, Markdown,
generated files or lockfiles with the JS formatter. Use `vp fmt --check`,
`vp lint` and `vp test run` for the full developer checks in CI.

Normal Blood builds, tests and Deltick users must not require Node, pnpm or
other JavaScript tooling. Keep JavaScript dependencies in `devDependencies`
for developer hooks and policy checks only; use pnpm, not Bun. Release
automation in `releases/deltick.sh` reads conventional first-parent subjects,
and release PRs use `chore(release): vX.Y.Z`; keep both working when changing
the policy.

See the [verification](README.md#verification) and
[contributing](CONTRIBUTING.md) guides for Blood commands.
