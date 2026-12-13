// VariableInlining, FunctionInlining and ArgumentInlining from Minifier/inlining.fs.

///|
fn Function::preserved(f : Function, o : Options) -> Bool {
  entry(f.name, o) || (o.hlsl && !f.semantics.is_empty())
}

///|
fn Analysis::mark_inlining(a : Analysis) -> Unit {
  for _, overloads in a.fns {
    guard overloads is [info] else { continue }
    let f = info.def
    guard f.body.list() is [Jump("return", Some(body))] else { continue }
    let mut recursive = false
    body.visit(fn(x) {
      if x is Call(Var(v), args) &&
        v.name == f.name &&
        args.length() == f.args.length() {
        recursive = true
      }
    })
    if recursive {
      continue
    }
    if f.pragma == Some(false) ||
      f.preserved(a.options) ||
      f.name.has_prefix("noinline_") ||
      info.sites.is_empty() {
      continue
    }
    if f.pragma != Some(true) && !f.name.has_prefix("i_") {
      if a.options.no_inlining ||
        (info.sites.length() > 1 && !body.trivial()) ||
        f.args.any(x => x.0.output() || a.vars[x.1.sym.binding].written) {
        continue
      }
      let mut safe = true
      body.visit(fn(e) {
        if e is Var(v) &&
          v.binding >= 0 &&
          a.vars[v.binding].scope is GlobalScope &&
          info.sites.any(site => site.1.get(v.name) != Some(v.binding)) {
          safe = false
        }
      })
      for (values, _) in info.sites {
        for i, x in values {
          if !a.pure_expr(x) {
            safe = false
          }
          if a.vars[f.args[i].1.sym.binding].uses > 1 &&
            !x.trivial() &&
            !(x is Var(v) &&
            v.binding >= 0 &&
            !(a.vars[v.binding].scope is GlobalScope)) {
            safe = false
          }
        }
      }
      if !safe {
        continue
      }
    }
    info.inline_body = Some(body)
  }
  for v in a.vars {
    let d = v.decl
    if v.scope is Parameter ||
      v.ty.external() ||
      d.sym.name.has_prefix("noinline_") {
      continue
    }
    if (
        d.sym.name.has_prefix("i_") ||
        (v.scope is Local && v.ty.spec[0].s.contains("sampler"))
      ) &&
      d.init is Some(_) {
      v.inline_value = d.init
      v.remove = true
      continue
    }
    if a.options.no_inlining || v.written {
      continue
    }
    if !v.shadowed &&
      v.scope is Local &&
      v.uses == 0 &&
      (d.init is None || (d.init is Some(e) && a.pure_expr(e))) {
      v.remove = true
      continue
    }
    guard d.init is Some(e) else { continue }
    if e is Init(_) {
      continue
    }
    let simple = e.trivial() ||
      (
        a.options.aggressive_inlining &&
        (match e {
          Var(refvar) | Dot(Var(refvar), _) =>
            refvar.binding >= 0 &&
            !a.vars[refvar.binding].remove &&
            a.constant(e)
          Op(op, args) => !assign_op(op) && args.all(x => x.trivial())
          Call(Var(f), args) =>
            builtin_pure(f.name) && args.all(x => x.trivial())
          _ => false
        })
      )
    if simple ||
      (
        !v.shadowed &&
        v.scope is Local &&
        v.direct == 1 &&
        v.uses == 1 &&
        a.constant(e)
      ) {
      v.inline_value = Some(e)
      v.remove = true
    }
  }
}

///|
fn Expr::copy_bound(e : Expr) -> Expr {
  e.replace(fn(x) {
    match x {
      Var(v) => Var({ name: v.name, binding: v.binding, })
      _ => x
    }
  })
}

///|
fn Analysis::expand(a : Analysis, e : Expr, depth~ : Int32 = 0) -> Expr {
  if depth > 128 {
    return e
  }
  match e {
    Var(v) if v.binding >= 0 && a.vars[v.binding].inline_value is Some(value) =>
      a.expand(value.copy_bound(), depth=depth + 1)
    Call(Var(f), args) if a.resolve_call(f.name, args.length()) is Some(g) &&
      g.inline_body is Some(body) => {
      let actual = args.map(x => a.expand(x, depth=depth + 1))
      let params : Map[Int32, Expr] = Map([])
      for i, arg in g.def.args {
        params[arg.1.sym.binding] = actual[i]
      }
      let result = body.replace(fn(x) {
        match x {
          Var(v) if params.get(v.binding) is Some(z) => z.copy_bound()
          Var(v) => Var({ name: v.name, binding: v.binding, })
          _ => x
        }
      })
      a.expand(result, depth=depth + 1)
    }
    _ => e.children(v => a.expand(v, depth=depth + 1))
  }
}

///|
/// Resolve again before specializing parameters. A changed arity changes overload resolution.
fn inline_arguments(code : Array[Top], o : Options) -> Unit {
  let a = analyze(code, o, false)
  for _, overloads in a.fns {
    guard overloads is [g] else { continue }
    let f = g.def
    if f.preserved(o) ||
      g.sites.is_empty() ||
      a.fns
      .keys()
      .any(k => {
        k.has_prefix(f.name + "#") && k != proto(f.name, f.args.length())
      }) {
      continue
    }
    let decls : Array[Stmt] = []
    let args = []
    let remove : Array[Int32] = []
    for i, (ty, d) in f.args {
      let value = g.sites[0].0[i]
      if !ty.output() &&
        a.constant(value, argument=true) &&
        g.sites.all(site => site.0[i].text() == value.text()) {
        d.init = Some(value.copy_bound())
        let t = { ..ty, qualifiers: ty.qualifiers.filter(q => q.s == "const"), }
        decls.insert(0, Decl(t, [d]))
        remove.push(i)
      } else {
        args.push((ty, d))
      }
    }
    if !remove.is_empty() {
      for (values, _) in g.sites {
        for j = remove.length() - 1; j >= 0; j = j - 1 {
          ignore(values.remove(remove[j]))
        }
      }
      f.args = args
      decls.append(f.body.list())
      f.body = Block(decls)
    }
  }
}
