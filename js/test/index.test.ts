import { assert, test } from "vite-plus/test";
import * as api from "@nuskey8/shader-minifier";

const { minify } = api;

test("matches upstream for small operands and unsupported interface block instances", () => {
  assert.equal(
    minify("out vec4 color;void main(){color=vec4(1e-19*1e19);}", { noRenaming: true }),
    "out vec4 color;void main(){color=vec4(1);}",
  );
  assert.throws(
    () =>
      minify("uniform Params{vec4 color;}params;out vec4 result;void main(){result=params.color;}"),
    SyntaxError,
    "Interface block instance names are not supported",
  );
});

test("public API", () => assert.deepEqual(Object.keys(api), ["minify"]));
test("Wasm exports match the original externals fixture", () => {
  const src = "uniform int i,n,e; int f(){return i;} int g(){return n;} int h(){return e;}";
  assert.deepEqual(minify(src, { withMap: true, noRemoveUnused: true }), {
    code: "uniform int i,n,r;int t(){return i;}int u(){return n;}int e(){return r;}",
    externals: { i: "i", n: "n", e: "r" },
  });
});

test("field names, preserved uniforms and UTF-8", () => {
  const src = "// Color 🌈\nuniform vec4 color; void main(){ gl_FragColor=color.xyzw; }";
  assert.equal(
    minify(src, { fieldNames: "rgba", preserveExternals: true }),
    "uniform vec4 color;void main(){gl_FragColor=color.rgba;}",
  );
  assert.equal(
    minify('#define TITLE "Color 🌈"\nvoid main() {}'),
    '#define TITLE "Color 🌈"\nvoid main(){}',
  );
});

test("reusable after errors", () => {
  assert.throws(() => minify("void main(){"), SyntaxError);

  assert.equal(minify("void main() { }"), "void main(){}");
});

test("preprocessor state is local to each call", () => {
  const source = "#ifdef DEBUG\nint flag;\n#endif";
  assert.equal(
    minify(source, { preprocess: true, noRenaming: true, defines: ["DEBUG"] }),
    "int flag;",
  );
  assert.equal(minify(source, { preprocess: true }), "");
  assert.throws(() => minify("#if 1", { preprocess: true }), SyntaxError);
});

test("one minify call shares external names without sharing preprocessor state", () => {
  const stage = "#version 460\nuniform Uniform1 { vec4 field; };";
  const code = "#version 460\nuniform Uniform1{vec4 U;};";
  assert.deepEqual(minify([stage, stage], { withMap: true }), {
    code: [code, code],
    externals: { field: "U" },
  });
  assert.deepEqual(
    minify(["#define A 1\nvoid main(){x=A;}", "void main(){x=A;}"], { preprocess: true }),
    ["void main(){x=1;}", "void main(){x=A;}"],
  );
  assert.throws(() => minify([stage, "void main(){"]), SyntaxError);
  assert.deepEqual(minify([]), []);
});
