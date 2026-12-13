import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { build, createServer } from "vite";
import { assert, expect, onTestFinished, test } from "vite-plus/test";
import shaderMinifier from "@nuskey8/vite-shader-minifier";

const shader = "// Fragment\nuniform vec4 color; void main() { gl_FragColor = color.xyzw; }";

async function project(files: Record<string, string>) {
  const root = await mkdtemp(join(tmpdir(), "shader-minifier-"));
  onTestFinished(() => rm(root, { recursive: true, force: true }));
  for (const [name, source] of Object.entries(files)) await writeFile(join(root, name), source);
  return { root, configFile: false, logLevel: "silent" } as const;
}

test("build exports shader strings without shipping the minifier or changing raw imports", async () => {
  const config = await project({
    "main.ts": `export { default as shader } from "./color.frag";
                export { default as raw } from "./color.frag?raw";
                export { default as url } from "./color.frag?url";
                export { default as vertex } from "./vertex.hlsl";`,
    "color.frag": shader,
    "vertex.hlsl":
      "static const float2 p[1]={{0.,1.,},};float4 VS(uint id:SV_VertexID):SV_POSITION{return float4(p[id],0.,1.);}",
  });
  const result = await build({
    ...config,
    plugins: [shaderMinifier({ fieldNames: "rgba" })],
    build: {
      write: false,
      minify: false,
      lib: { entry: join(config.root, "main.ts"), formats: ["es"], fileName: "bundle" },
    },
  });
  const bundle = Array.isArray(result) ? result[0] : result;
  assert("output" in bundle);
  const { code } = bundle.output[0];
  assert.notInclude(code, "WebAssembly");
  const output = await import(
    /* @vite-ignore */ "data:text/javascript;base64," + Buffer.from(code).toString("base64")
  );
  assert.equal(output.shader, "uniform vec4 color;void main(){gl_FragColor=color.rgba;}");
  assert.equal(output.raw, shader);
  assert.match(output.url, /^data:/);
  assert.include(output.vertex, "p[1]={{0.,1.}};");
  assert.include(output.vertex, ":SV_POSITION");
});

test("dev server respects project-relative filters and surfaces parse failures", async () => {
  const config = await project({
    "color.shader": shader,
    "ignored.shader": "export default 123;",
    "broken.shader": "void main() {",
  });
  const server = await createServer({
    ...config,
    plugins: [
      shaderMinifier({ include: "*.shader", exclude: "ignored.shader", preserveExternals: false }),
    ],
    server: { middlewareMode: true, ws: false, watch: null },
    optimizeDeps: { noDiscovery: true },
  });
  try {
    const { default: code } = await server.ssrLoadModule("/color.shader");
    assert.notInclude(code, "color");
    assert.include(code, "gl_FragColor");
    assert.equal((await server.ssrLoadModule("/ignored.shader")).default, 123);
    await expect(server.transformRequest("/broken.shader")).rejects.toThrow("Missing }");
  } finally {
    await server.close();
  }
});
