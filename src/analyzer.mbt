// Declaration resolution, assignment tracking and effects from Minifier/analyzer.fs.

///|
priv enum Scope {
  GlobalScope
  Parameter
  ForInit
  Local
}

///|
priv struct Variable {
  ty : Ty
  decl : Binding
  scope : Scope
  mut written : Bool
  mut uses : Int32
  depth : Int32
  mut shadowed : Bool
  mut direct : Int32
  mut inline_value : Expr?
  mut remove : Bool
}

///|
priv struct FunctionInfo {
  def : Function
  sites : Array[(Array[Expr], Map[String, Int32])]
  mut impure : Bool
  mut inline_body : Expr?
}

///|
priv struct Analysis {
  vars : Array[Variable]
  fns : Map[String, Array[FunctionInfo]]
  options : Options
  sizes : Array[(Token, Expr)]
  structs : Map[String, Bool]
  second : Bool
}

///|
fn proto(name : String, n : Int32) -> String {
  name + "#" + n.to_string()
}

///|
fn Analysis::resolve_call(
  a : Analysis,
  name : String,
  n : Int32,
) -> FunctionInfo? {
  match a.fns.get(proto(name, n)) {
    Some([f]) => Some(f)
    _ => None
  }
}

///|
fn builtin_pure(s : String) -> Bool {
  // Shader Minifier's pure casts are the GLSL scalar, vector and matrix types.
  (builtin_type(s) && s != "void" && !s.contains("sampler")) ||
  s
  is ("acos"
  | "acosh"
  | "asin"
  | "asinh"
  | "atan"
  | "atanh"
  | "cos"
  | "cosh"
  | "degrees"
  | "radians"
  | "sin"
  | "sinh"
  | "tan"
  | "tanh"
  | "abs"
  | "ceil"
  | "clamp"
  | "dFdx"
  | "dFdy"
  | "exp"
  | "exp2"
  | "floor"
  | "fma"
  | "fract"
  | "fwidth"
  | "inversesqrt"
  | "isinf"
  | "isnan"
  | "log"
  | "log2"
  | "max"
  | "min"
  | "mix"
  | "mod"
  | "noise"
  | "pow"
  | "round"
  | "roundEven"
  | "sign"
  | "smoothstep"
  | "sqrt"
  | "step"
  | "trunc"
  | "cross"
  | "distance"
  | "dot"
  | "equal"
  | "faceforward"
  | "length"
  | "normalize"
  | "notEqual"
  | "reflect"
  | "refract"
  | "texture"
  | "textureLod"
  | "texture2D"
  | "texelFetch"
  | "textureLodOffset")
}

///|
fn Analysis::pure_call(a : Analysis, name : String, n : Int32) -> Bool {
  match a.fns.get(proto(name, n)) {
    Some([f]) => !f.impure
    Some(_) => false
    None => builtin_pure(name)
  }
}

///|
fn assign_op(op : String) -> Bool {
  precedence(op) == 1 || op is ("++" | "--" | "$++" | "$--")
}

///|
fn Analysis::effects(a : Analysis, e : Expr) -> Array[Expr] {
  let out = []
  fn visit(x : Expr) -> Unit {
    match x {
      Num(_) | Var(_) => ()
      Dot(v, _) | Cast(_, v) => visit(v)
      Index(v, i) => {
        visit(v)
        if i is Some(y) {
          visit(y)
        }
      }
      Call(Var(f), args) if a.pure_call(f.name, args.length()) =>
        for v in args {
          visit(v)
        }
      Call(Dot(v, "length"), args) | Call(Index(v, None), args) => {
        visit(v)
        for z in args {
          visit(z)
        }
      }
      Call(Index(v, Some(i)), args) => {
        visit(v)
        visit(i)
        for z in args {
          visit(z)
        }
      }
      Op("?:", [c, y, n]) =>
        if a.pure_expr(y) && a.pure_expr(n) {
          visit(c)
        } else {
          out.push(x)
        }
      Op(op, _) if assign_op(op) => out.push(x)
      Op(_, args) | Init(args) =>
        for v in args {
          visit(v)
        }
      _ => out.push(x)
    }
  }
  visit(e)
  out
}

///|
fn Analysis::pure_expr(a : Analysis, e : Expr) -> Bool {
  a.effects(e).is_empty()
}

///|
fn analyze(code : Array[Top], options : Options, second : Bool) -> Analysis {
  let a : Analysis = {
    vars: [],
    sizes: [],
    structs: Map([]),
    fns: Map([]),
    options,
    second,
  }
  let global : Map[String, Int32] = Map([])
  let functions : Array[FunctionInfo] = []
  for top in code {
    if top is Fn(f) {
      let key = proto(f.name, f.args.length())
      if !a.fns.contains(key) {
        a.fns[key] = []
      }
      let info : FunctionInfo = {
        def: f,
        sites: [],
        impure: false,
        inline_body: None,
      }
      a.fns[key].push(info)
      functions.push(info)
    }
  }
  for top in code {
    match top {
      Global(Raw([kw, name, body, ..])) if kw.s == "struct" && body.s == "{" =>
        a.structs[name.s] = true
      Global(Decl(ty, _)) if ty.spec is [kw, name, body] &&
        kw.s == "struct" &&
        body.s == "{" => a.structs[name.s] = true
      _ => ()
    }
  }
  let mut effects = false
  let mut depth = 0
  fn resolve(
    e : Expr,
    env : Map[String, Int32],
    write : Bool,
    direct : Bool,
  ) -> Unit {
    match e {
      Var(v) => {
        v.binding = env.get(v.name).unwrap_or(-1)
        if v.binding >= 0 {
          let d = a.vars[v.binding]
          d.uses += 1
          if direct && d.depth == depth {
            d.direct += 1
          }
          if write {
            d.written = true
          }
          if (d.scope is GlobalScope && write) ||
            (d.scope is Parameter && d.ty.output()) {
            effects = true
          }
        } else if !(v.name is ("true" | "false")) {
          effects = true
        }
      }
      Call(Var(f), args) => {
        let info = a.resolve_call(f.name, args.length())
        if info is Some(callee) {
          callee.sites.push((args, env.copy()))
        }
        if !a.pure_call(f.name, args.length()) {
          effects = true
        }
        for i, arg in args {
          let writable = match info {
            Some(g) => g.def.args[i].0.output()
            None if f.name == "modf" => i == 1
            None => false
          }
          resolve(arg, env, writable, direct)
        }
      }
      Call(f, args) => {
        resolve(f, env, false, direct)
        for x in args {
          resolve(x, env, false, direct)
        }
      }
      Op(op, args) =>
        for i, x in args {
          resolve(x, env, i == 0 && assign_op(op), direct)
        }
      Dot(x, _) => resolve(x, env, write, direct)
      Index(x, i) => {
        resolve(x, env, write, direct)
        if i is Some(v) {
          resolve(v, env, false, direct)
        }
      }
      Cast(_, v) => resolve(v, env, false, direct)
      Init(args) =>
        for x in args {
          resolve(x, env, false, direct)
        }
      Verbatim(_) => effects = true
      Num(_) => ()
    }
  }
  fn bind(
    env : Map[String, Int32],
    ty : Ty,
    d : Binding,
    scope : Scope,
    direct : Bool,
  ) {
    for size in ty.spec + d.suffix {
      if size.s == "[" && !size.items.is_empty() {
        let e = expression(size.items) catch { _ => continue }
        resolve(e, env, false, direct)
        a.sizes.push((size, e))
      }
    }
    if d.init is Some(e) {
      resolve(e, env, false, direct)
    }
    d.sym.binding = a.vars.length()
    a.vars.push({
      ty,
      decl: d,
      scope,
      depth,
      shadowed: false,
      written: false,
      uses: 0,
      direct: 0,
      inline_value: None,
      remove: false,
    })
    if d.sym.name != "" {
      env[d.sym.name] = d.sym.binding
    }
  }
  fn stmt(s : Stmt, env : Map[String, Int32], direct : Bool) -> Unit {
    match s {
      Block(b) => {
        let inner = env.copy()
        let names : Map[String, Int32] = Map([])
        for x in b {
          stmt(x, inner, direct)
          if x is Decl(_, vars) {
            for d in vars {
              if names.get(d.sym.name) is Some(index) {
                a.vars[index].shadowed = true
              }
              names[d.sym.name] = d.sym.binding
            }
          }
        }
      }
      Decl(ty, ds) =>
        for d in ds {
          bind(env, ty, d, Local, direct)
        }
      Eval(e) | Jump(_, Some(e)) => resolve(e, env, false, direct)
      Jump("discard", _) | Raw(_) => effects = true
      Jump(_, None) => ()
      If(c, y, n) => {
        resolve(c, env, false, direct)
        stmt(y, env.copy(), direct)
        if n is Some(x) {
          stmt(x, env.copy(), direct)
        }
      }
      For(init, c, inc, b) => {
        let inner = if options.hlsl { env } else { env.copy() }
        if init is Some(Decl(ty, ds)) {
          for d in ds {
            bind(inner, ty, d, ForInit, false)
          }
        } else if init is Some(x) {
          stmt(x, inner, false)
        }
        if c is Some(e) {
          resolve(e, inner, false, false)
        }
        if inc is Some(e) {
          resolve(e, inner, false, false)
        }
        depth += 1
        stmt(b, inner, true)
        depth -= 1
      }
      While(c, b) | DoWhile(c, b) => {
        resolve(c, env, false, false)
        depth += 1
        stmt(b, env.copy(), true)
        depth -= 1
      }
      Switch(c, cases) => {
        resolve(c, env, false, false)
        let inner = env.copy()
        for (label, stmts) in cases {
          if label is Some(e) {
            resolve(e, inner, false, false)
          }
          for x in stmts {
            stmt(x, inner, false)
          }
        }
      }
    }
  }
  let mut idx = 0
  for top in code {
    match top {
      Global(Decl(ty, ds)) =>
        for d in ds {
          bind(global, ty, d, GlobalScope, false)
        }
      Global(_) => ()
      Fn(f) => {
        let env = global.copy()
        effects = false
        for (ty, d) in f.args {
          bind(env, ty, d, Parameter, false)
        }
        stmt(f.body, env, true)
        functions[idx].impure = effects
        idx += 1
      }
    }
  }
  a
}

///|
fn Expr::trivial(e : Expr) -> Bool {
  match e {
    Num(_) => true
    Var(v) => v.name is ("true" | "false")
    _ => false
  }
}

///|
fn Analysis::constant(a : Analysis, e : Expr, argument~ : Bool = false) -> Bool {
  match e {
    Verbatim(_) => !argument
    Num(_) => true
    Var(v) if v.name is ("false" | "true") => argument
    Var(v) if v.binding >= 0 => {
      let d = a.vars[v.binding]
      !d.written && (!argument || d.scope is GlobalScope)
    }
    Call(Var(f), args) =>
      a.pure_call(f.name, args.length()) &&
      (!argument || builtin_pure(f.name)) &&
      args.all(x => a.constant(x, argument~))
    Op(op, args) => !assign_op(op) && args.all(x => a.constant(x, argument~))
    Dot(x, _) if !argument => a.constant(x)
    Index(x, i) if !argument =>
      a.constant(x) && (i is None || (i is Some(v) && a.constant(v)))
    Cast(_, x) if !argument => a.constant(x)
    _ => false
  }
}
