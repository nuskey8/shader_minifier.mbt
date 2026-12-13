import bytes from "../../_build/wasm/release/build/wasm/wasm.wasm";

interface Options {
  hlsl?: boolean;
  fieldNames?: "xyzw" | "rgba" | "stpq";
  preserveExternals?: boolean;
  preserveAllGlobals?: boolean;
  noRenaming?: boolean;
  noRenamingList?: string[];
  aggressiveInlining?: boolean;
  moveDeclarations?: boolean;
  noInlining?: boolean;
  noRemoveUnused?: boolean;
  noSequence?: boolean;
  noOverloading?: boolean;
  preprocess?: boolean;
  defines?: string[];
  preprocessNoExpand?: string[];
}

interface Output<T> {
  code: T;
  externals: Record<string, string>;
}

const encoder = new TextEncoder();
const decoder = new TextDecoder();

let input: Uint8Array;
const output: number[] = [];

const { instance } = await WebAssembly.instantiate(bytes, {
  shader: {
    read: (i: number) => input[i],
    write: (byte: number) => {
      output.push(byte);
    },
  },
});

const run = instance.exports.minify as (length: number) => number;

type Source = string | readonly string[];
type Code<T> = T extends string ? string : string[];
export function minify<T extends Source>(
  source: T,
  options: Options & { withMap: true },
): Output<Code<T>>;
export function minify<T extends Source>(
  source: T,
  options?: Options & { withMap?: false },
): Code<T>;
export function minify<T extends Source>(
  source: T,
  options: Options & { withMap?: boolean },
): Code<T> | Output<Code<T>>;
export function minify(
  source: Source,
  options: Options & { withMap?: boolean } = {},
): string | string[] | Output<string | string[]> {
  input = encoder.encode(
    JSON.stringify([
      typeof source === "string" ? [source] : source,
      {
        hlsl: options.hlsl ?? false,
        field_names: (options.fieldNames ?? "xyzw").toUpperCase(),
        preserve_externals: options.preserveExternals ?? false,
        preserve_all_globals: options.preserveAllGlobals ?? false,
        no_renaming: options.noRenaming ?? false,
        no_renaming_list: options.noRenamingList ?? [],
        aggressive_inlining: options.aggressiveInlining ?? false,
        move_declarations: options.moveDeclarations ?? false,
        no_inlining: options.noInlining ?? false,
        no_remove_unused: options.noRemoveUnused ?? false,
        no_overloading: options.noOverloading ?? false,
        no_sequence: options.noSequence ?? false,
        preprocess: options.preprocess ?? false,
        defines: options.defines ?? [],
        preprocess_no_expand: options.preprocessNoExpand ?? [],
      },
    ]),
  );
  output.length = 0;
  run(input.length);
  const result: string | Output<string[]> = JSON.parse(decoder.decode(Uint8Array.from(output)));
  if (typeof result === "string") throw new SyntaxError(result);
  const code = typeof source === "string" ? result.code[0] : result.code;
  return options.withMap ? { code, externals: result.externals } : code;
}
