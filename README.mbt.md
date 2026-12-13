# Shader Minifier for MoonBit

A MoonBit port of [Shader Minifier 1.6.1](https://github.com/laurentlb/shader-minifier/tree/7b61419a167a6382ae996c9e2c9b1bdac45186d3). 

## MoonBit

```sh
moon add nuskey8/shader_minifier
```

```mbt check
///|
test {
  let source = "void main() { gl_FragColor = vec4(1.0, 1.0, 1.0, 1.0); }"
  assert_eq(
    @shader_minifier.minify(source),
    "void main(){gl_FragColor=vec4(1);}",
  )
  let defaults : @shader_minifier.Options = Default::default()
  let result = @shader_minifier.minify_with_map(
    "uniform vec4 color; void main() { gl_FragColor = color; }",
    options={ ..defaults, preserve_externals: true, },
  )
  assert_eq(result.code, "uniform vec4 color;void main(){gl_FragColor=color;}")
  let stages = @shader_minifier.minify_many([source, source])
  assert_eq(stages.code.length(), 2)
}
```

## TypeScript and WebAssembly

```sh
npm add @nuskey8/shader-minifier
```

```ts
import { minify } from "@nuskey8/shader-minifier";

const source = "uniform vec4 color; void main() { gl_FragColor = color; }";
const shader = minify(source, { preserveExternals: true });
const { code, externals } = minify(source, { withMap: true });
console.log(shader, code, externals.color ?? "color");

const [vertex, fragment] = minify([
  "out vec4 tint; void main(){ tint=vec4(1.); gl_Position=vec4(0.); }",
  "in vec4 tint; out vec4 color; void main(){ color=tint; }",
]);
```

## Vite plugin

```sh
vp add -D @nuskey8/vite-shader-minifier
```

Register the plugin in `vite.config.ts`.

```ts
import { defineConfig } from "vite-plus";
import shaderMinifier from "@nuskey8/vite-shader-minifier";

export default defineConfig({
  plugins: [shaderMinifier()],
});
```

Add the type reference to `vite-env.d.ts`.

```ts
/// <reference types="@nuskey8/vite-shader-minifier/client" />
```

Import a shader as its minified source string in your application.

```ts
import vertex from "./scene.vert";
import fragment from "./scene.frag";
import original from "./scene.frag?raw";
```

The plugin handles `.glsl`, `.vert`, `.frag`, `.geom`, `.tesc`, `.tese`, `.comp`, `.vs`, `.fs`, and `.hlsl`. It enables HLSL mode for `.hlsl` files. Imports with queries, including `?raw` and `?url`, keep Vite's normal behavior.

## Options

| MoonBit | TypeScript | Effect |
| --- | --- | --- |
| `hlsl` | `hlsl` | Handle HLSL semantics, array initializers, and resource types. |
| `preprocess` | `preprocess` | Expand macros and evaluate conditional directives. |
| `defines` | `defines` | Supply preprocessor definitions such as `["DEBUG", "LEVEL=2"]`. |
| `preprocess_no_expand` | `preprocessNoExpand` | Evaluate these macros in conditions and keep their names in the emitted code. |
| `field_names` | `fieldNames` | Select `XYZW`, `RGBA`, or `STPQ` in MoonBit or the corresponding lowercase string in TypeScript. |
| `preserve_externals` | `preserveExternals` | Keep external identifiers such as uniforms and stage inputs and outputs. |
| `preserve_all_globals` | `preserveAllGlobals` | Keep names of global variables and functions. |
| `no_renaming` | `noRenaming` | Disable identifier renaming. |
| `no_renaming_list` | `noRenamingList` | Keep additional names alongside `main` and `mainImage`. |
| `no_overloading` | `noOverloading` | Avoid sharing function names across different signatures. |
| `aggressive_inlining` | `aggressiveInlining` | Allow more expressions to be inlined at multiple use sites. |
| `move_declarations` | `moveDeclarations` | Group local declarations of the same type. |
| `no_inlining` | `noInlining` | Disable inlining. |
| `no_remove_unused` | `noRemoveUnused` | Keep unused functions. Uninitialized locals may still be simplified. |
| `no_sequence` | `noSequence` | Disable merging statements with the comma operator. |

## Development

Install MoonBit, Vite+, and Node.js 24 or later.

```sh
vp install --frozen-lockfile
vp run build
vp check
vp run test
```

## Compatibility

The port follows the parser, reference and side-effect analysis, inlining, rewriting, variable reuse, and name selection passes of Shader Minifier at revision `7b61419a167a6382ae996c9e2c9b1bdac45186d3`.

With that revision checked out, run a quick comparison against the single-input unit fixtures.

```sh
vp run compare /path/to/shader-minifier
```

For an exact comparison, build the upstream CLI and pass its assembly as the second argument. Only this check requires .NET.

```sh
dotnet build /path/to/shader-minifier/ShaderMinifier
vp run compare /path/to/shader-minifier /path/to/shader-minifier/artifacts/bin/ShaderMinifier/debug/ShaderMinifier.dll
```

All 139 active cases in the pinned `tests/commands.txt` match the upstream JSON output for shader text, including whitespace, and external name mappings. A mismatch or zero comparisons results in a nonzero exit code.

The library covers source minification and renaming. The original command-line interface, host-language output formats, symbol map files, and transformation traces are outside its API. The tests do not establish identical numerical behavior or diagnostics for every input. Use a shader compiler to validate generated code and test the rendering on your target GPU.

## License

This project uses the [Apache License 2.0](LICENSE). [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt) contains Shader Minifier's attribution and complete upstream license.
