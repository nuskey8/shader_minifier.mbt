import { defineConfig } from "vite-plus";

export default defineConfig({
  lint: { options: { typeAware: true, typeCheck: true } },
  fmt: { ignorePatterns: ["_build/**", "**/dist/**", "README*.md"] },
});
