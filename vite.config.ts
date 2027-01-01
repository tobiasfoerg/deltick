import { defineConfig } from "vite-plus";

export default defineConfig({
  fmt: {
    singleQuote: false,
    ignorePatterns: [
      ".github/workflows/checks.yml",
      "**/*.blood",
      "**/*.md",
      "package.lock",
      "pnpm-lock.yaml",
    ],
  },
  lint: {
    ignorePatterns: [
      "**/*.blood",
      "**/*.md",
      "node_modules/**",
      "out/**",
      "package.lock",
      "pnpm-lock.yaml",
    ],
  },
  staged: {
    "*.{js,mjs,cjs,ts,mts,cts,jsx,tsx}": ["vp fmt", "vp lint"],
    "*.{json,jsonc}": "vp fmt",
  },
  test: {
    include: ["tests/**/*.test.mjs"],
  },
});
