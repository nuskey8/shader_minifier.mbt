import { defineConfig } from "vite-plus";

export default defineConfig({
  pack: {
    entry: ["src/index.ts"],
    platform: "node",
    target: "es2022",
    format: "esm",
    dts: true,
    copy: [{ from: ["../LICENSE", "../THIRD_PARTY_NOTICES.txt"], to: "." }],
  },
});
