# @nuskey8/shader-minifier

A MoonBit port of [Shader Minifier](https://github.com/laurentlb/shader-minifier).

```sh
vp add @nuskey8/shader-minifier
```

```ts
import { minify } from "@nuskey8/shader-minifier";

const source = "uniform vec4 color; void main() { gl_FragColor = color; }";
const shader = minify(source, { preserveExternals: true });
// uniform vec4 color;void main(){gl_FragColor=color;}

const { code, externals } = minify(source, { withMap: true });
const uniformName = externals.color ?? "color";

const [vertex, fragment] = minify([
  "out vec4 tint; void main(){ tint=vec4(1.); gl_Position=vec4(0.); }",
  "in vec4 tint; out vec4 color; void main(){ color=tint; }",
]);
```

## License

Apache-2.0. See the included `LICENSE` and `THIRD_PARTY_NOTICES.txt` for the full license and Shader Minifier attribution.
