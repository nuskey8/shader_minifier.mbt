import { execFileSync } from "node:child_process";
import { isDeepStrictEqual } from "node:util";
import { readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { minify } from "@nuskey8/shader-minifier";

const [, , root, assembly] = process.argv;
if (!root) throw new Error("Pass the path to the upstream checkout");
const read = (path: string) => readFileSync(join(root, path), "utf8");
let total = 0,
  failed = 0;
for (const line of read("tests/commands.txt").split("\n")) {
  if (!line.trim() || line.trim().startsWith("#")) continue;
  const flags = [...line.matchAll(/"([^"]+)"|(\S+)/g)].map((m) => m[1] ?? m[2]);
  const output = flags.splice(flags.indexOf("-o"), 2)[1];
  const inputs = flags.filter((f) => /\.(frag|vert|hlsl|glsl)$/.test(f));
  const mode = flags.includes("--format") ? flags[flags.indexOf("--format") + 1] : "c-variables";
  if (
    !assembly &&
    (!output.startsWith("tests/unit/") ||
      inputs.length !== 1 ||
      !["indented", "text", "c-variables", "c-array"].includes(mode))
  )
    continue;
  const { code, externals } = minify(inputs.map(read), {
    withMap: true,
    hlsl: flags.includes("--hlsl") || inputs[0].endsWith(".hlsl"),
    preprocess: flags.includes("--preprocess"),
    defines: flags.flatMap((f, i) => (f === "-D" ? [flags[i + 1]] : [])),
    preprocessNoExpand: flags.includes("--preprocess-no-expand")
      ? flags[flags.indexOf("--preprocess-no-expand") + 1].split(",")
      : [],
    noRenaming: flags.includes("--no-renaming"),
    aggressiveInlining: flags.includes("--aggressive-inlining"),
    moveDeclarations: flags.includes("--move-declarations"),
    noInlining: flags.includes("--no-inlining"),
    noOverloading: flags.includes("--no-overloading"),
    noSequence: flags.includes("--no-sequence"),
    noRemoveUnused: flags.includes("--no-remove-unused"),
    preserveExternals: flags.includes("--preserve-externals"),
    preserveAllGlobals: flags.includes("--preserve-all-globals"),
    noRenamingList: flags.includes("--no-renaming-list")
      ? flags[flags.indexOf("--no-renaming-list") + 1].split(",")
      : [],
  });

  total++;
  let expected: string[], mapping: Record<string, string> | undefined;
  if (assembly) {
    const args = flags.filter(
      (f, i) => f !== "--export-kkp-symbol-maps" && f !== "--format" && flags[i - 1] !== "--format",
    );
    const raw = execFileSync(
      "dotnet",
      [resolve(assembly), "--format", "json", "-o", "-", ...args],
      { cwd: root, encoding: "utf8" },
    );
    const result = JSON.parse(raw);
    expected = inputs.map((path) => result.shaders[path]);
    mapping = result.mappings;
  } else {
    const file = read(output);
    const text = file.startsWith("// Generated")
      ? [...file.matchAll(/^\s*(".*")[,;]?$/gm)].map((m) => JSON.parse(m[1]) as string).join("")
      : file;
    if (!text) throw new Error("No shader in " + output);
    expected = [text.replace(/\s/g, "")];
    code[0] = code[0].replace(/\s/g, "");
  }
  const i = expected.findIndex((shader, i) => shader !== code[i]);
  const mapDiff = mapping !== undefined && !isDeepStrictEqual(mapping, externals);
  if (i >= 0 || mapDiff) {
    failed++;
    console.log("diff", output, i >= 0 ? inputs[i] : "", mapDiff ? "externals" : "");
  }
}
console.log(
  total - failed,
  "/",
  total,
  assembly ? "matched exactly including externals" : "matched ignoring whitespace",
);
if (!total || failed) process.exitCode = 1;
