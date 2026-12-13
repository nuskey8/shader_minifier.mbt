// Statement and block transforms from Minifier/rewriter.fs.

///|
fn assignment(e : Expr) -> (Ident, Expr)? {
  match e {
    Op("=", [Var(v), x]) => Some((v, x))
    Op(op, [Var(v), x]) if precedence(op) == 1 =>
      Some((v, binary(op[:op.length() - 1].to_owned(), Var(v), x)))
    _ => None
  }
}

///|
fn collapse(e : Expr) -> (Ident, Expr)? {
  match e {
    Op(",", [x, Op("=", [Var(v), z])]) => Some((v, binary(",", x, z)))
    _ => assignment(e)
  }
}

///|
fn Analysis::merge(a : Analysis, s : Stmt, t : Stmt) -> Array[Stmt]? {
  match (s, t) {
    (Eval(_), For(None, c, i, b)) => return Some([For(Some(s), c, i, b)])
    (Decl(_, [d]), Jump("return", Some(Var(v)))) if d.sym.binding == v.binding &&
      d.init is Some(_) => return Some([Jump("return", d.init)])
    (Eval(x), Jump("return", Some(Var(v)))) if assignment(x) is Some((w, rhs)) &&
      w.binding == v.binding &&
      v.binding >= 0 &&
      !(a.vars[v.binding].scope is GlobalScope) &&
      !a.vars[v.binding].ty.output() => return Some([Jump("return", Some(rhs))])
    _ => ()
  }
  guard t is Eval(y) &&
    assignment(y) is Some((v, rhs)) &&
    v.binding >= 0 &&
    !(a.vars[v.binding].scope is GlobalScope) else {
    return None
  }
  let init = match s {
    Decl(_, [d]) if d.sym.binding == v.binding => d.init
    Eval(x) if assignment(x) is Some((w, z)) && w.binding == v.binding =>
      Some(z)
    _ => return None
  }
  let mut uses = 0
  rhs.visit(fn(e) { if e is Var(w) && w.binding == v.binding { uses += 1 } })
  let value = if uses == 0 {
    if s is Eval(_) && init is Some(x) {
      return Some([Eval(x), t])
    }
    let effects = if init is Some(x) { a.effects(x) } else { [] }
    effects.push(rhs)
    sequence(effects)
  } else if uses == 1 && init is Some(x) && a.pure_expr(x) && a.pure_expr(rhs) {
    rhs.replace(fn(e) {
      if e is Var(w) && w.binding == v.binding {
        x
      } else {
        e
      }
    })
  } else {
    return None
  }
  if s is Decl(_, [d]) {
    d.init = Some(value)
    Some([s])
  } else {
    Some([Eval(binary("=", Var(v), value))])
  }
}

///|
fn block(b : Array[Stmt]) -> Stmt {
  if b is [s] && !(s is (Decl(_, _) | Raw(_))) {
    s
  } else {
    Block(b)
  }
}

///|
fn Analysis::squeeze(a : Analysis, s : Stmt) -> Stmt {
  guard !a.options.no_sequence && s is Block(b) && b.length() > 1 else {
    return s
  }
  let values = []
  for i, stmt in b {
    match stmt {
      Eval(e) => values.push(e)
      Jump("return", Some(e)) if i == b.length() - 1 => {
        values.push(e)
        return Jump("return", Some(sequence(values)))
      }
      _ => return s
    }
  }
  Eval(sequence(values))
}

///|
fn continues(s : Stmt) -> Bool {
  match s {
    Jump("continue", _) => true
    Block(b) => b.any(continues)
    If(_, y, n) => continues(y) || (n is Some(x) && continues(x))
    Switch(_, cases) => cases.any(c => c.1.any(continues))
    _ => false
  }
}

///|
fn branch(c : Expr, y : Stmt, n : Stmt?) -> Stmt {
  if truth(c) == Some(true) {
    return y
  }
  if truth(c) == Some(false) {
    return n.unwrap_or(Block([]))
  }
  if n is Some(Block([])) {
    return branch(c, y, None)
  }
  if y is Block([]) && n is None {
    return Eval(c)
  }
  if c is Op("!", [cond]) && n is Some(z) {
    return branch(cond, z, Some(y))
  }
  if y is Eval(x) &&
    n is Some(Eval(z)) &&
    collapse(x) is Some((v, l)) &&
    collapse(z) is Some((w, r)) &&
    v.name == w.name {
    return Eval(binary("=", Var(v), Op("?:", [c, l, r])))
  }
  If(c, y, n)
}

///|
fn Analysis::rewrite_stmt(
  a : Analysis,
  s : Stmt,
  params~ : Array[(Ty, Binding)] = [],
) -> Stmt {
  fn expr(x : Expr) -> Expr {
    a.expand(x).replace(e => a.simplify(e))
  }
  fn stmt(x : Stmt) -> Stmt {
    a.rewrite_stmt(x)
  }
  match s {
    Block(b) => block(a.rewrite_block(b.map(stmt), params))
    Decl(t, ds) => {
      let keep = ds.filter(d => !a.vars[d.sym.binding].remove)
      for d in keep {
        d.init = d.init.map(expr)
      }
      Decl(t, keep)
    }
    Eval(x) => Eval(expr(x))
    Jump(k, x) => Jump(k, x.map(expr))
    Raw(_) => s
    If(c, y, n) =>
      branch(expr(c), a.squeeze(stmt(y)), n.map(x => a.squeeze(stmt(x))))
    For(init, c, i, b) =>
      For(init.map(stmt), c.map(expr), i.map(expr), a.squeeze(stmt(b)))
    DoWhile(c, b) => DoWhile(expr(c), a.squeeze(stmt(b)))
    While(c, b) => {
      let body = stmt(b)
      let xs = body.list()
      if xs.last() is Some(Eval(x)) &&
        !continues(body) &&
        !xs.any(v => v is Decl(_, _)) {
        ignore(xs.pop())
        For(None, Some(expr(c)), Some(x), block(xs))
      } else {
        For(None, Some(expr(c)), None, a.squeeze(body))
      }
    }
    Switch(c, cases) =>
      Switch(expr(c), cases.map(pair => (pair.0.map(expr), pair.1.map(stmt))))
  }
}

///|
fn Analysis::rewrite_block(
  a : Analysis,
  b : Array[Stmt],
  params : Array[(Ty, Binding)],
) -> Array[Stmt] {
  let raw = b.any(s => s is Raw(_))
  let items : Array[Stmt] = []
  for s in b {
    if s is Decl(_, []) {
      continue
    }
    items.push(s)
    while items.length() >= 2 {
      let i = items.length() - 2
      guard a.merge(items[i], items[i + 1]) is Some(xs) else { break }
      ignore(items.pop())
      ignore(items.pop())
      items.append(xs)
      if xs.length() == 2 {
        break
      }
    }
    if !raw && s is Jump(_, _) {
      break
    }
  }
  let body : Array[Stmt] = []
  fn add(s : Stmt) {
    if s is Block(xs) && !xs.any(x => x is Decl(_, _)) {
      body.append(xs)
    } else {
      body.push(s)
    }
  }
  for s in items {
    match s {
      Eval(e) => {
        let effects = a.effects(e)
        if !effects.is_empty() {
          body.push(Eval(sequence(effects)))
        }
      }
      If(c, y, Some(n)) if y.list().last() is Some(Jump("return", _)) => {
        body.push(If(c, y, None))
        add(if n is Decl(_, _) { Block([n]) } else { n })
      }
      _ => add(s)
    }
  }
  for i = body.length() - 2; i >= 0; i = i - 1 {
    if body[i] is If(c, Jump("return", Some(x)), None) &&
      body[i + 1] is Jump("return", Some(y)) {
      body[i] = Jump("return", Some(Op("?:", [c, x, y])))
      ignore(body.remove(i + 1))
    }
  }
  if !raw {
    if !a.options.no_remove_unused {
      a.eliminate_stores(body, params)
    }
    if a.second {
      reuse(body, params)
    }
  }
  let out : Array[Stmt] = []
  let groups : Map[String, Array[Binding]] = Map([])
  for s in body {
    if s is Decl(t, ds) {
      if out.last() is Some(Decl(prev, values)) &&
        can_join(t, ds, prev, values, a.options) {
        values.append(ds)
        continue
      }
      if !raw && a.options.move_declarations && !t.has("const") {
        if groups.get(t.text()) is Some(first) {
          let mut shadows = false
          for d in ds {
            if d.init is Some(e) {
              e.visit(fn(x) {
                if x is Var(v) && v.name == d.sym.name {
                  shadows = true
                }
              })
            }
          }
          if shadows {
            out.push(s)
            continue
          }
          for d in ds {
            first.push({ ..d, init: None, })
            if d.init is Some(e) {
              out.push(Eval(binary("=", Var(d.sym), e)))
            }
          }
          continue
        }
        groups[t.text()] = ds
      }
    }
    out.push(s)
  }
  out
}

///|
fn single_flow(s : Stmt) -> Bool {
  match s {
    Block(xs) => xs.all(single_flow)
    Eval(_) | Jump(_, _) | Decl(_, _) => {
      let mut simple = true
      s.exprs(fn(e) {
        e.visit(fn(x) { if x is Op("?:" | "&&" | "||", _) { simple = false } })
      })
      simple
    }
    _ => false
  }
}

///|
fn Analysis::eliminate_stores(
  a : Analysis,
  b : Array[Stmt],
  params : Array[(Ty, Binding)],
) -> Unit {
  let locals : Map[Int32, Bool] = Map([])
  let live : Map[Int32, Bool] = Map([])
  let mut start = b.length()
  while start > 0 && single_flow(b[start - 1]) {
    start -= 1
  }
  if start == 0 {
    for (t, d) in params {
      locals[d.sym.binding] = true
      if t.output() {
        live[d.sym.binding] = true
      }
    }
  }
  for i = start; i < b.length(); i = i + 1 {
    if b[i] is Decl(_, ds) {
      for d in ds {
        locals[d.sym.binding] = true
      }
    }
  }
  if locals.is_empty() {
    return
  }
  fn scan(e : Expr) -> Expr {
    match e {
      Var(v) => {
        live[v.binding] = true
        e
      }
      Op(op, [lhs, rhs]) if precedence(op) == 1 => {
        let mut base = lhs
        while base is Dot(x, _) {
          base = x
        }
        if base is Var(v) && locals.contains(v.binding) {
          let dead = !live.contains(v.binding)
          if lhs is Var(_) {
            live.remove(v.binding)
          }
          if op != "=" {
            live[v.binding] = true
          }
          let value = scan(rhs)
          if dead {
            if op == "=" {
              value
            } else {
              binary(op[:op.length() - 1].to_owned(), lhs, value)
            }
          } else {
            binary(op, lhs, value)
          }
        } else {
          let value = scan(rhs)
          binary(op, scan(lhs), value)
        }
      }
      Call(Var(f), args) if a.resolve_call(f.name, args.length()) is Some(info) => {
        for i, arg in args {
          if info.def.args[i].0.has("out") && arg is Var(v) {
            live.remove(v.binding)
          }
        }
        for i, arg in args {
          if !info.def.args[i].0.has("out") || !(arg is Var(_)) {
            args[i] = scan(arg)
          }
        }
        e
      }
      Op(_, args) | Call(_, args) | Init(args) => {
        for j = args.length() - 1; j >= 0; j = j - 1 {
          args[j] = scan(args[j])
        }
        if e is Call(f, _) {
          ignore(scan(f))
        }
        e
      }
      _ => e.children(scan)
    }
  }
  fn rewrite(xs : Array[Stmt], first : Int32) -> Unit {
    for i = xs.length() - 1; i >= first; i = i - 1 {
      match xs[i] {
        Decl(_, ds) =>
          for j = ds.length() - 1; j >= 0; j = j - 1 {
            let d = ds[j]
            if d.init is Some(x) {
              if locals.contains(d.sym.binding) &&
                !live.contains(d.sym.binding) &&
                a.pure_expr(x) {
                d.init = None
              } else {
                d.init = Some(scan(x))
              }
            }
          }
        Eval(e) => xs[i] = Eval(scan(e))
        Jump(k, e) => xs[i] = Jump(k, e.map(scan))
        Block(inner) => rewrite(inner, 0)
        _ => ()
      }
    }
  }
  rewrite(b, start)
}

///|
fn reuse(b : Array[Stmt], params : Array[(Ty, Binding)]) -> Unit {
  let previous : Array[Array[(Ty, Binding)]] = []
  for i, s in b {
    guard s is Decl(t, ds) && !t.has("const") && !ds.is_empty() else {
      continue
    }
    let candidates : Array[(Ty, Binding)] = []
    for j = previous.length() - 1; j >= 0; j = j - 1 {
      candidates.append(previous[j])
    }
    for idx in (if ds.length() == 1 { [0] } else { [0, ds.length() - 1] }) {
      let d = ds[idx]
      if d.init is Some(Init(_)) ||
        t.spec.any(z => z.s == "[" && z.items.is_empty()) ||
        d.suffix.any(z => z.s == "[" && z.items.is_empty()) {
        continue
      }
      let choices = candidates.copy()
      if idx > 0 {
        for k = 0; k < idx; k = k + 1 {
          choices.push((t, ds[k]))
        }
      }
      choices.append(params)
      for (ty, other) in choices {
        if other.sym.name == "" ||
          ty.output() ||
          t.text() != ty.text() ||
          print_code(d.suffix) != print_code(other.suffix) {
          continue
        }
        let rest : Array[Stmt] = []
        if idx == 0 && ds.length() > 1 {
          rest.push(Decl(t, ds[1:].to_owned()))
        }
        rest.append(b[i + 1:])
        let mut used = false
        for x in rest {
          x.exprs(fn(e) {
            e.visit(fn(v) {
              if v is Var(w) && w.name == other.sym.name {
                used = true
              }
            })
          })
        }
        if used {
          continue
        }
        // reuseExistingVarDecl matches identifier spellings in the remaining statements.
        for x in rest {
          x.exprs(fn(e) {
            e.visit(fn(v) {
              if v is Var(w) && w.name == d.sym.name {
                w.name = other.sym.name
              }
            })
          })
        }
        ignore(ds.remove(idx))
        if ds.is_empty() {
          ignore(b.remove(i))
        }
        if d.init is Some(x) {
          b.insert(
            if idx == 0 {
              i
            } else {
              i + 1
            },
            Eval(binary("=", Var(id(other.sym.name)), x)),
          )
        }
        return
      }
    }
    previous.push(ds.map(d => (t, d)))
  }
}

///|
fn can_join(
  t : Ty,
  ds : Array[Binding],
  prev : Ty,
  values : Array[Binding],
  o : Options,
) -> Bool {
  if t.text() != prev.text() {
    return false
  }
  if !o.hlsl {
    return true
  }
  let dim = print_code(ds[0].suffix)
  ds.all(d => print_code(d.suffix) == dim) &&
  values.all(d => print_code(d.suffix) == dim)
}

///|
fn cleanup(code : Array[Top], o : Options) -> Unit {
  let out : Array[Top] = []
  let functions = []
  for top in code {
    match top {
      Fn(_) => functions.push(top)
      Global(Decl(t, ds)) =>
        if out.last() is Some(Global(Decl(prev, values))) &&
          can_join(t, ds, prev, values, o) {
          values.append(ds)
        } else {
          out.push(top)
        }
      Global(_) => {
        out.append(functions)
        functions.clear()
        out.push(top)
      }
    }
  }
  code.clear()
  code.append(out)
  code.append(functions)
}

///|
fn optimize(code : Array[Top], options : Options) -> Unit {
  for second in [false, true] {
    for pass = 0; pass < 21; pass = pass + 1 {
      let before = print_code(program_tokens(code))
      let a = analyze(code, options, second)
      if !options.no_remove_unused {
        let n = code.length()
        code.retain(fn(t) {
          match t {
            Fn(f) if !f.preserved(options) &&
              a.resolve_call(f.name, f.args.length()) is Some(g) =>
              !g.sites.is_empty()
            _ => true
          }
        })
        if code.length() != n {
          continue
        }
      }
      a.mark_inlining()
      for (size, e) in a.sizes {
        let items = a.expand(e).replace(x => a.simplify(x)).tokens()
        size.items.clear()
        size.items.append(items)
      }
      let result : Array[Top] = []
      for t in code {
        match t {
          Fn(f) => {
            if a.resolve_call(f.name, f.args.length()) is Some(g) &&
              g.inline_body is Some(_) {
              continue
            }
            f.body = a.rewrite_stmt(f.body, params=f.args)
            result.push(t)
          }
          Global(s) => {
            let x = a.rewrite_stmt(s)
            if !(x is Decl(_, [])) {
              result.push(Global(x))
            }
          }
        }
      }
      code.clear()
      code.append(result)
      if !options.no_inlining {
        inline_arguments(code, options)
      }
      if before == print_code(program_tokens(code)) {
        break
      }
    }
  }
  cleanup(code, options)
}
