// Adapted from Shader Minifier's namemodel.fs and renamer.fs (Apache-2.0).

///|
priv struct Model {
  text : Array[Int32]
  counts : Map[Int32, Int32]
  contexts : Map[Int32, Int32]
  positions : Map[Int32, Array[Int32]]
}

///|
fn placeholder(c : Int32) -> Bool {
  c >= 0xe000 && c <= 0xf8ff
}

///|
fn Model::new(code : String) -> Model {
  let model : Model = {
    text: code.to_array().map(c => c.to_int()),
    counts: Map([]),
    contexts: Map([]),
    positions: Map([]),
  }
  for i, c in model.text {
    if placeholder(c) {
      if !model.positions.contains(c) {
        model.positions[c] = []
      }
      model.positions[c].push(i)
    } else {
      model.add(i, i)
    }
  }
  model
}

///|
/// Enumerate preceding contexts of length zero through three, shortest first.
fn Model::grams(
  self : Model,
  pos : Int32,
  visit : (Int32, Int32, Int32) -> Unit,
) -> Unit {
  let mut prefix = 0
  for len = 0; len <= 3 && len <= pos; len = len + 1 {
    if len > 0 {
      let c = self.text[pos - len]
      if placeholder(c) {
        break
      }
      prefix = prefix | ((c & 255) << (8 * (len - 1)))
    }
    let ctx = (1 << (8 * len)) | prefix
    visit(pos - len, ctx, (ctx << 8) | (self.text[pos] & 255))
  }
}

///|
fn Model::add(self : Model, pos : Int32, limit : Int32) -> Unit {
  if placeholder(self.text[pos]) {
    return
  }
  self.grams(pos, fn(first, ctx, key) {
    if first <= limit {
      self.contexts[ctx] = self.contexts.get(ctx).unwrap_or(0) + 1
      self.counts[key] = self.counts.get(key).unwrap_or(0) + 1
    }
  })
}

///|
fn Model::choose(
  self : Model,
  id : Int32,
  reserved : Map[String, Bool],
  candidates : Array[String],
) -> String {
  let uses = self.positions[id]
  let letters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_"
  let mut considered = 0
  let mut best = ""
  let mut cost = 1.0e100
  for width = 1; width <= 2; width = width + 1 {
    for i = 0; i < (if width == 1 { 1 } else { letters.length() }); i = i + 1 {
      if width == 2 && considered >= 40 {
        break
      }
      for c in letters {
        let name = if width == 1 {
          c.to_string()
        } else {
          letters[i:i + 1].to_owned() + c.to_string()
        }
        if (if candidates.is_empty() {
            reserved.contains(name)
          } else {
            !candidates.contains(name)
          }) ||
          name == "if" ||
          name == "do" ||
          name == "in" {
          continue
        }
        if width == 2 {
          if considered >= 40 {
            break
          }
          considered += 1
        }
        for pos in uses {
          self.text[pos] = c.to_int()
        }
        let mut bits = 0.0
        for j, pos in uses {
          let next = uses.get(j + 1).unwrap_or(self.text.length())
          for k = pos; k < next && k <= pos + 3; k = k + 1 {
            if placeholder(self.text[k]) {
              continue
            }
            let mut p = 1.0 / 96.0
            self.grams(k, fn(_, ctx, key) {
              p = (self.counts.get(key).unwrap_or(0).to_double() + p) /
                (self.contexts.get(ctx).unwrap_or(0).to_double() + 1.0)
            })
            bits -= @math.log2(p)
          }
        }
        if bits < cost || (bits == cost && name < best) {
          cost = bits
          best = name
        }
      }
    }
    if best != "" {
      break
    }
  }
  if best == "" {
    best = "v" + id.to_string()
    while reserved.contains(best) {
      best += "v"
    }
  }
  for pos in uses {
    self.text[pos] = id
  }
  for pos in uses {
    self.text[pos] = best[best.length() - 1].to_int()
    for k = pos; k < self.text.length() && k <= pos + 3; k = k + 1 {
      self.add(k, pos)
    }
  }
  best
}

///|
fn builtin_type(s : String) -> Bool {
  match s {
    "float"
    | "int"
    | "uint"
    | "bool"
    | "double"
    | "void"
    | "vec2"
    | "vec3"
    | "vec4"
    | "ivec2"
    | "ivec3"
    | "ivec4"
    | "uvec2"
    | "uvec3"
    | "uvec4"
    | "bvec2"
    | "bvec3"
    | "bvec4"
    | "dvec2"
    | "dvec3"
    | "dvec4"
    | "mat2"
    | "mat3"
    | "mat4"
    | "dmat2"
    | "dmat3"
    | "dmat4" => true
    _ =>
      (
        (
          (s.has_prefix("mat") && s.length() == 6) ||
          (s.has_prefix("dmat") && s.length() == 7)
        ) &&
        s[s.length() - 3] is ('2'..<='4') &&
        s[s.length() - 2] == 'x' &&
        s[s.length() - 1] is ('2'..<='4')
      ) ||
      s.has_prefix("sampler") ||
      s.has_prefix("isampler") ||
      s.has_prefix("usampler")
  }
}

///|
fn walk(ts : Array[Token], visit : (Token) -> Unit) -> Unit {
  for t in ts {
    visit(t)
    walk(t.items, visit)
  }
}

///|
fn entry(name : String, o : Options) -> Bool {
  name == "main" || name == "mainImage" || o.no_renaming_list.contains(name)
}

///|
/// An HLSL struct can have template arguments and a base class before the body.
fn struct_start(a : Array[Token], body : Int32) -> Int32? {
  for i = body - 1; i >= 0; i = i - 1 {
    match a[i].s {
      "struct" => return Some(i)
      ";" | "{" | "(" | "=" | "[" => break
      _ => ()
    }
  }
  None
}

///|
/// Struct methods have their own identifiers and are not member variables.
fn block_members(a : Array[Token]) -> Array[Token] {
  let members = []
  let p = parser(a)
  while p.peek() != "" {
    let start = p.i
    while !(p.peek() is ("" | ";")) {
      p.i += 1
    }
    let end = p.i
    ignore(p.accept(";"))
    let field = parser(a[start:end].to_owned())
    ignore(field.ty()) catch {
      _ => continue
    }
    if field.peek(n=1) == "(" {
      continue
    }
    while ident(field.peek()) {
      members.push(a[start + field.i])
      while !(field.peek() is ("" | ",")) {
        field.i += 1
      }
      ignore(field.accept(","))
    }
  }
  members
}

///|
fn disambiguate(
  code : Array[Top],
  o : Options,
  index : Int32,
) -> Map[String, Map[String, Bool]] {
  let a = analyze(code, o, false)
  let keys : Map[Int32, String] = Map([])
  for i, v in a.vars {
    let name = v.decl.sym.name
    if (
        !(v.scope is GlobalScope) ||
        (index > 0 && !v.ty.external() && !o.hlsl && !o.preserve_all_globals)
      ) &&
      name != "" &&
      !entry(name, o) &&
      !name.has_prefix("gl_") {
      let key = (if v.scope is GlobalScope { "global$" } else { "local$" }) +
        index.to_string() +
        "$" +
        i.to_string()
      keys[i] = key
      v.decl.sym.name = key
    }
  }
  fn bind(e : Expr) {
    e.visit(fn(x) {
      if x is Var(v) && keys.get(v.binding) is Some(key) {
        v.name = key
      }
    })
  }
  for top in code {
    match top {
      Fn(f) => f.body.exprs(bind)
      Global(s) => s.exprs(bind)
    }
  }
  for (size, x) in a.sizes {
    bind(x)
    size.items.clear()
    size.items.append(x.tokens())
  }
  let conflicts : Map[String, Map[String, Bool]] = Map([])
  fn enter(s : Stmt, parent : Map[String, Bool]) -> Map[String, Bool] {
    let uses : Map[String, Bool] = Map([])
    s.exprs(fn(e) {
      e.visit(fn(x) {
        if x is Var(v) &&
          (!v.name.has_prefix("local$") || parent.contains(v.name)) {
          uses[v.name] = true
        }
      })
    })
    return uses
  }
  fn register_var(env : Map[String, Bool], d : Binding) {
    conflicts[d.sym.name] = env.copy()
    env[d.sym.name] = true
  }
  fn visit(s : Stmt, env : Map[String, Bool]) -> Unit {
    match s {
      Decl(_, ds) =>
        for d in ds {
          register_var(env, d)
        }
      For(init, _, _, body) => {
        let inner = enter(s, env)
        if init is Some(Decl(_, vars)) {
          for d in vars {
            register_var(if o.hlsl { env } else { inner }, d)
            inner[d.sym.name] = true
          }
        }
        visit(body, inner)
      }
      Block(stmts) => {
        let inner = env.copy()
        for x in stmts {
          visit(x, inner)
        }
      }
      If(_, y, n) => {
        visit(y, enter(y, env))
        if n is Some(x) {
          visit(x, enter(x, env))
        }
      }
      While(_, body) | DoWhile(_, body) => visit(body, enter(s, env))
      Switch(_, cases) => {
        let inner = env.copy()
        for pair in cases {
          for x in pair.1 {
            visit(x, inner)
          }
        }
      }
      _ => ()
    }
  }
  for top in code {
    if top is Fn(f) {
      let env = enter(f.body, Map([]))
      for (_, d) in f.args {
        register_var(env, d)
      }
      visit(f.body, env)
    }
  }
  conflicts
}

///|
fn rename(
  code : Array[Top],
  files : Array[Array[Token]],
  o : Options,
  conflicts : Map[String, Map[String, Bool]],
) -> Map[String, String] raise ParseError {
  let ts : Array[Token] = []
  for file in files {
    ts.append(file)
  }
  let exports : Map[String, String] = Map([])
  let accessed : Map[String, Bool] = Map([])
  fn find_fields(a : Array[Token]) -> Unit {
    for i, t in a {
      if i > 0 && a[i - 1].s == "." {
        accessed[t.s] = true
      }
      find_fields(t.items)
    }
  }
  find_fields(ts)
  let structures : Map[String, Bool] = Map([])
  let fields : Map[String, String] = Map([])
  let synthetic : Map[String, String] = Map([])
  fn collect_fields(tokens : Array[Token]) -> Unit {
    for i, t in tokens {
      if t.s == "{" && struct_start(tokens, i) is Some(start) {
        if start + 1 < i {
          let name = tokens[start + 1]
          if tokens[start + 2].s == "<" && !entry(name.s, o) {
            let key = "type$" + synthetic.length().to_string()
            synthetic[key] = name.s
            name.s = key
          }
          structures[name.s] = true
        }
        for v in block_members(t.items) {
          if (!accessed.contains(v.s) || swizzle(v.s, XYZW) == None) &&
            !entry(v.s, o) {
            let key = "field$" + v.s
            fields[v.s] = key
            synthetic[key] = v.s
            v.s = key
          }
        }
      } else {
        collect_fields(t.items)
      }
    }
  }
  collect_fields(ts)
  let signatures : Map[String, Array[String]] = Map([])
  let external_functions : Map[String, Bool] = Map([])
  for item in code {
    if item is Fn(f) {
      if !signatures.contains(f.name) {
        signatures[f.name] = []
      }
      signatures[f.name].push(f.args.map(p => print_code(p.0.spec)).join(","))
      if o.hlsl && !f.semantics.is_empty() {
        external_functions[f.name] = true
      }
    }
  }
  let names : Array[String] = []
  let globals : Map[String, Bool] = Map([])
  let external : Map[String, Bool] = Map([])
  let reserved : Map[String, Bool] = Map([])
  let blocked : Map[String, Bool] = Map([])
  for name in o.no_renaming_list {
    reserved[name] = true
  }
  for name, _ in structures {
    reserved[name] = true
  }
  walk(ts, fn(t) {
    let key = macro_name(t.s)
    if key != "" {
      reserved[key] = true
      blocked[key] = true
    }
  })
  fn record_name(s : String, global : Bool, ext : Bool) {
    if builtin_type(s) ||
      (o.hlsl && hlsl_type(s)) ||
      !ident(s) ||
      entry(s, o) ||
      s.has_prefix("gl_") {
      blocked[s] = true
    } else {
      if !names.contains(s) {
        names.push(s)
      }
      if global {
        globals[s] = true
        if (
            o.preserve_all_globals &&
            !structures.contains(s) &&
            !s.has_prefix("field$")
          ) ||
          (ext && o.preserve_externals) {
          blocked[s] = true
        }
      }
      if ext {
        external[s] = true
      }
    }
  }
  fn scan(a : Array[Token], global : Bool, params : Bool) -> Unit {
    let mut ext = false
    let mut decl = false
    for i, t in a {
      if global && o.hlsl && resource_name(a, i) is Some(idx) {
        record_name(a[idx].s, true, true)
      }
      if t.s == "{" && struct_start(a, i) is Some(start) {
        if start + 1 < i {
          record_name(a[start + 1].s, global, false)
        }
        for v in block_members(t.items) {
          if v.s.has_prefix("field$") {
            record_name(v.s, true, false)
          } else {
            blocked[v.s] = true
          }
        }
        if i + 1 < a.length() && ident(a[i + 1].s) {
          record_name(a[i + 1].s, global, false)
        }
        continue
      }
      if t.s
        is ("uniform"
        | "in"
        | "out"
        | "inout"
        | "varying"
        | "attribute"
        | "buffer"
        | "cbuffer") {
        ext = global
      }
      // Members of uninstanced interface blocks are external globals.
      if ext &&
        t.s == "{" &&
        i > 0 &&
        (ident(a[i - 1].s) || (i >= 2 && a[i - 2].s == "register")) {
        for v in block_members(t.items) {
          record_name(v.s, true, true)
        }
        ext = false
        decl = false
        continue
      }
      if t.s == ";" || t.s == "{" {
        ext = false
        decl = false
      }
      if i > 0 &&
        ident(t.s) &&
        (t.separate || (!params && decl && a[i - 1].s == ",")) {
        record_name(
          t.s,
          global,
          ext ||
          external_functions.contains(t.s) ||
          (global && o.hlsl && (i + 1 >= a.length() || a[i + 1].s != "(")),
        )
        decl = true
      }
      if t.s == "{" ||
        (
          t.s == "(" &&
          i > 0 &&
          (a[i - 1].s == "for" || (global && a[i - 1].separate))
        ) {
        scan(t.items, false, t.s == "(" && a[i - 1].s != "for")
      }
    }
  }
  let ids : Map[String, Int32] = Map([])
  let ordered = []
  for file in files {
    let start = names.length()
    scan(file, true, false)
    let fresh = names[start:].to_owned()
    ordered.append(fresh.filter(s => globals.contains(s)))
    ordered.append(fresh.filter(s => !globals.contains(s)))
  }
  if ordered.length() > 6400 {
    raise ParseError("Too many identifiers for renaming")
  }
  for name in ordered {
    if !blocked.contains(name) {
      ids[name] = 0xe000 + ids.length()
    }
  }
  if ids.is_empty() {
    walk(ts, fn(t) { if synthetic.get(t.s) is Some(raw) { t.s = raw } })
    return exports
  }
  // A local may shadow names absent from every function in which it occurs.
  let scopes : Map[Int32, Map[Int32, Bool]] = Map([])
  let mut scope = 0
  fn replace(a : Array[Token], top : Bool) -> Unit {
    for i, t in a {
      let is_field = i > 0 && a[i - 1].s == "."
      let key = if is_field {
        fields.get(t.s).unwrap_or("")
      } else if top && i > 0 && a[i - 1].s == ":" && o.hlsl {
        ""
      } else {
        t.s
      }
      if ids.get(key) is Some(id) {
        t.s = id.to_char().unwrap().to_string()
        if !scopes.contains(id) {
          scopes[id] = Map([])
        }
        if !top {
          scopes[id][scope] = true
        }
      }
      if synthetic.get(t.s) is Some(raw) {
        t.s = raw
      }
      replace(t.items, false)
      if top && t.s == "{" {
        scope += 1
      }
    }
  }
  replace(ts, true)
  let model = Model::new(
    files.map(file => print_code(file, output=true)).join("\u0000"),
  )
  let chosen : Map[String, String] = Map([])
  let overloads : Map[String, Array[String]] = Map([])
  let assigned_fields : Map[String, Bool] = Map([])
  for key, _ in accessed {
    if !fields.contains(key) && blocked.contains(key) {
      assigned_fields[key] = true
    }
  }
  let allocated : Array[(Int32, String, String)] = []
  for name in ordered {
    if blocked.contains(name) {
      reserved[name] = true
      continue
    }
    if ids.get(name) is Some(id) {
      if name.has_prefix("field$") {
        let short = model.choose(id, assigned_fields, [])
        assigned_fields[short] = true
        chosen[id.to_char().unwrap().to_string()] = short
        continue
      }
      let unavailable = reserved.copy()
      let global = globals.contains(name)
      for (other, short, original) in allocated {
        if conflicts.get(name) is Some(uses) &&
          !uses.contains(original) &&
          !structures.contains(original) {
          continue
        }
        if (global && globals.contains(original)) ||
          scopes[id].keys().any(k => scopes[other].contains(k)) {
          unavailable[short] = true
        }
      }
      let candidates : Array[String] = []
      if !o.no_overloading && signatures.get(name) is Some(sigs) {
        for short, taken in overloads {
          if !sigs.any(sig => taken.contains(sig)) {
            candidates.push(short)
          }
        }
      }
      let short = model.choose(id, unavailable, candidates)
      if signatures.get(name) is Some(sigs) {
        if !overloads.contains(short) {
          overloads[short] = []
        }
        overloads[short].append(sigs)
      }
      allocated.push((id, short, name))
      chosen[id.to_char().unwrap().to_string()] = short
      if external.contains(name) {
        exports[name] = short
      }
    }
  }
  walk(ts, fn(t) { if chosen.get(t.s) is Some(s) { t.s = s } })
  exports
}

///|
/// Printer.isIdentChar uses Char.IsLetterOrDigit on char(1000 + uniqueId).
/// Category transitions (L or Nd) in that interval, indexed from the first ID.
let letter_boundaries : Array[Int32] = [
  1001, 1014, 1015, 1154, 1162, 1328, 1329, 1367, 1369, 1370, 1376, 1417, 1488, 1515,
  1519, 1523, 1568, 1611, 1632, 1642, 1646, 1648, 1649, 1748, 1749, 1750, 1765, 1767,
  1774, 1789, 1791, 1792, 1808, 1809, 1810, 1840, 1869, 1958, 1969, 1970, 1984, 2027,
  2036, 2038, 2042, 2043, 2048, 2070, 2074, 2075, 2084, 2085, 2088, 2089, 2112, 2137,
  2144, 2155, 2160, 2184, 2185, 2192, 2208, 2250, 2308, 2362, 2365, 2366, 2384, 2385,
  2392, 2402, 2406, 2416, 2417, 2433, 2437, 2445, 2447, 2449, 2451, 2473, 2474, 2481,
  2482, 2483, 2486, 2490, 2493, 2494, 2510, 2511, 2524, 2526, 2527, 2530, 2534, 2546,
  2556, 2557, 2565, 2571, 2575, 2577, 2579, 2601, 2602, 2609, 2610, 2612, 2613, 2615,
  2616, 2618, 2649, 2653, 2654, 2655, 2662, 2672, 2674, 2677, 2693, 2702, 2703, 2706,
  2707, 2729, 2730, 2737, 2738, 2740, 2741, 2746, 2749, 2750, 2768, 2769, 2784, 2786,
  2790, 2800, 2809, 2810, 2821, 2829, 2831, 2833, 2835, 2857, 2858, 2865, 2866, 2868,
  2869, 2874, 2877, 2878, 2908, 2910, 2911, 2914, 2918, 2928, 2929, 2930, 2947, 2948,
  2949, 2955, 2958, 2961, 2962, 2966, 2969, 2971, 2972, 2973, 2974, 2976, 2979, 2981,
  2984, 2987, 2990, 3002, 3024, 3025, 3046, 3056, 3077, 3085, 3086, 3089, 3090, 3113,
  3114, 3130, 3133, 3134, 3160, 3163, 3164, 3166, 3168, 3170, 3174, 3184, 3200, 3201,
  3205, 3213, 3214, 3217, 3218, 3241, 3242, 3252, 3253, 3258, 3261, 3262, 3292, 3295,
  3296, 3298, 3302, 3312, 3313, 3315, 3332, 3341, 3342, 3345, 3346, 3387, 3389, 3390,
  3406, 3407, 3412, 3415, 3423, 3426, 3430, 3440, 3450, 3456, 3461, 3479, 3482, 3506,
  3507, 3516, 3517, 3518, 3520, 3527, 3558, 3568, 3585, 3633, 3634, 3636, 3648, 3655,
  3664, 3674, 3713, 3715, 3716, 3717, 3718, 3723, 3724, 3748, 3749, 3750, 3751, 3761,
  3762, 3764, 3773, 3774, 3776, 3781, 3782, 3783, 3792, 3802, 3804, 3808, 3840, 3841,
  3872, 3882, 3904, 3912, 3913, 3949, 3976, 3981, 4096, 4139, 4159, 4170, 4176, 4182,
  4186, 4190, 4193, 4194, 4197, 4199, 4206, 4209, 4213, 4226, 4238, 4239, 4240, 4250,
  4256, 4294, 4295, 4296, 4301, 4302, 4304, 4347, 4348, 4681, 4682, 4686, 4688, 4695,
  4696, 4697, 4698, 4702, 4704, 4745, 4746, 4750, 4752, 4785, 4786, 4790, 4792, 4799,
  4800, 4801, 4802, 4806, 4808, 4823, 4824, 4881, 4882, 4886, 4888, 4955, 4992, 5008,
  5024, 5110, 5112, 5118, 5121, 5741, 5743, 5760, 5761, 5787, 5792, 5867, 5873, 5881,
  5888, 5906, 5919, 5938, 5952, 5970, 5984, 5997, 5998, 6001, 6016, 6068, 6103, 6104,
  6108, 6109, 6112, 6122, 6160, 6170, 6176, 6265, 6272, 6277, 6279, 6313, 6314, 6315,
  6320, 6390, 6400, 6431, 6470, 6510, 6512, 6517, 6528, 6572, 6576, 6602, 6608, 6618,
  6656, 6679, 6688, 6741, 6784, 6794, 6800, 6810, 6823, 6824, 6917, 6964, 6981, 6989,
  6992, 7002, 7043, 7073, 7086, 7142, 7168, 7204, 7232, 7242, 7245, 7294, 7296, 7307,
  7312, 7355, 7357, 7360,
]

///|
fn placeholder_word(c : Int32) -> Bool {
  let code = c - 0xe000 + 1001
  let mut left = 0
  let mut right = letter_boundaries.length()
  while left < right {
    let mid = (left + right) / 2
    if letter_boundaries[mid] <= code {
      left = mid + 1
    } else {
      right = mid
    }
  }
  left % 2 == 1
}
