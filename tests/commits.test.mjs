import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { describe, expect, test } from "vite-plus/test";

const root = fileURLToPath(new URL("../", import.meta.url));
const headerLimit = 100;

function commitlint(message) {
  return spawnSync("node_modules/.bin/commitlint", [], {
    cwd: root,
    encoding: "utf8",
    input: message,
  });
}

describe("commitlint shared rules", () => {
  test.each([
    ["fix message", "fix(runner): retain timeout"],
    ["docs message", "docs: clarify README"],
    ["breaking bang", "feat(api)!: replace report"],
    ["breaking footer", "refactor: rename option\n\nBREAKING-CHANGE: migrate to choice"],
    ["release title", "chore(release): v0.2.0"],
    ["squash title with PR suffix", "feat(api)!: replace report (#12)"],
    ["header at limit", `feat: ${"x".repeat(headerLimit - 6)}`],
    ["long body line", `fix: short\n\n${"x".repeat(headerLimit + 1)}`],
  ])("accepts %s", (_label, message) => {
    const result = commitlint(message);
    expect(result.status, result.stdout + result.stderr).toBe(0);
  });

  test.each([
    ["missing type", "update picker"],
    ["unknown type", "other(ui): change"],
    ["merge commit", "Merge branch 'main'"],
    ["bare version", "v1.0.0"],
    ["empty subject", "fix: "],
    ["uppercase type", "FEAT: uppercase"],
    ["sentence subject", "fix(scope): Some message"],
    ["full stop subject", "fix: add timeout."],
    ["header over limit", `feat: ${"x".repeat(headerLimit - 5)}`],
    ["squash suffix over limit", `feat: ${"x".repeat(headerLimit - 6 - 5)} (#12)`],
  ])("rejects %s", (_label, message) => {
    const result = commitlint(message);
    expect(result.status, result.stdout + result.stderr).toBe(1);
  });
});

test("vp fmt emits double quotes from the shared config", () => {
  const result = spawnSync("node_modules/.bin/vp", ["fmt", "--stdin-filepath", "sample.js"], {
    cwd: root,
    encoding: "utf8",
    input: "export const value = 'single';\n",
  });
  expect(result.status, result.stderr).toBe(0);
  expect(result.stdout).toContain('export const value = "single";');
});
