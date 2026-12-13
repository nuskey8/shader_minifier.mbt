import { minify } from "@nuskey8/shader-minifier";
import { createFilter, type FilterPattern, type Plugin } from "vite";

type Options = Omit<NonNullable<Parameters<typeof minify>[1]>, "withMap"> & {
  include?: FilterPattern;
  exclude?: FilterPattern;
};

export default function shaderMinifier({
  include = /\.(glsl|vert|frag|geom|tesc|tese|comp|vs|fs|hlsl)$/i,
  exclude,
  preserveExternals = true,
  ...options
}: Options = {}): Plugin {
  let filter: ReturnType<typeof createFilter>;
  return {
    name: "vite-shader-minifier",
    enforce: "pre",
    configResolved({ root }) {
      filter = createFilter(include, exclude, { resolve: root });
    },
    transform(source, id) {
      if (id.includes("?") || !filter(id)) return;
      const code = minify(source, {
        ...options,
        preserveExternals,
        hlsl: options.hlsl ?? /\.hlsl$/i.test(id),
        withMap: false,
      });
      return { code: `export default ${JSON.stringify(code)};`, map: null };
    },
  };
}
