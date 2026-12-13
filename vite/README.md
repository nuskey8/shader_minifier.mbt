# @nuskey8/vite-shader-minifier

The Vite plugin runs `@nuskey8/shader-minifier` on the development server and during production builds.

```sh
vp add -D @nuskey8/vite-shader-minifier
```

```ts
// vite.config.ts
import { defineConfig } from "vite";
import shaderMinifier from "@nuskey8/vite-shader-minifier";

export default defineConfig({
  plugins: [shaderMinifier()],
});
```

For TypeScript, add this reference to `vite-env.d.ts`.

```ts
/// <reference types="@nuskey8/vite-shader-minifier/client" />
```

```ts
import vertex from "./scene.vert";
import fragment from "./scene.frag";
import original from "./scene.frag?raw";
```

Supported extensions are `.glsl`, `.vert`, `.frag`, `.geom`, `.tesc`, `.tese`, `.comp`, `.vs`, `.fs`, and `.hlsl`. Imports with query parameters such as `?raw` and `?url` bypass the plugin.

## Options

The plugin accepts the minification options of `@nuskey8/shader-minifier` except `withMap`.

```ts
shaderMinifier({
  include: ["src/shaders/**/*.vert", "src/shaders/**/*.frag"],
  exclude: "**/vendor/**",
  preprocess: true,
  defines: ["QUALITY=2"],
  fieldNames: "rgba",
});
```

## License

Apache-2.0. See the included `LICENSE` and `THIRD_PARTY_NOTICES.txt` for the full license and Shader Minifier attribution.
