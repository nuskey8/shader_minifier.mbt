import { defineConfig } from "vite-plus";

export default defineConfig({
  pack: {
    entry: ["src/index.ts"],
    platform: "neutral",
    target: "es2022",
    format: "esm",
    loader: { ".wasm": "binary" },
    dts: true,
    copy: [{ from: ["../LICENSE", "../THIRD_PARTY_NOTICES.txt"], to: "." }],
  },
});
