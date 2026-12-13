// Port of Minifier/printer.fs. Keep groups until after the compression model runs.

///|
fn group(s : String, items : Array[Token]) -> Token {
  { s, items, separate: false, }
}

///|
fn Expr::tokens(e : Expr, level~ : Int32 = 0) -> Array[Token] {
  let a : Array[Token] = []
  fn emit(e : Expr, l : Int32) -> Unit {
    let prec = match e {
      Op("?:", _) => 2
      Op(_, [_]) | Cast(_, _) => 14
      Op(op, _) => precedence(op)
      Num(s) if s.has_prefix("-") => 14
      _ => 15
    }
    if prec < l {
      a.push(group("(", e.tokens()))
      return
    }
    match e {
      Var(v) => a.push(tok(v.name))
      Num(s) if s.has_prefix("-") => {
        a.push(tok("-"))
        a.push(tok(s[1:].to_owned()))
      }
      Num(s) | Verbatim(s) => a.push(tok(s))
      Op("?:", [c, y, n]) => {
        emit(c, 3)
        a.push(tok("?"))
        emit(y, 0)
        a.push(tok(":"))
        emit(n, 2)
      }
      Op(op, [x]) if op.has_prefix("$") => {
        emit(x, 14)
        a.push(tok(op[1:].to_owned()))
      }
      Op(op, [x]) => {
        a.push(tok(op))
        emit(x, 14)
      }
      Op(op, [x, y]) => {
        emit(x, if prec == 1 { 2 } else { prec })
        a.push(tok(op))
        emit(y, if prec == 1 { 1 } else { prec + 1 })
      }
      Op(_, _) => abort("Invalid operator arity")
      Call(f, args) => {
        emit(f, 15)
        a.push(group("(", arg_tokens(args)))
      }
      Dot(x, s) => {
        emit(x, 15)
        a.push(tok("."))
        a.push(tok(s))
      }
      Index(x, idx) => {
        emit(x, 15)
        a.push(group("[", if idx is Some(i) { i.tokens() } else { [] }))
      }
      Cast(s, x) => {
        a.push(group("(", [tok(s)]))
        emit(x, 14)
      }
      Init(args) => a.push(group("{", arg_tokens(args)))
    }
  }
  emit(e, level)
  a
}

///|
fn arg_tokens(args : Array[Expr]) -> Array[Token] {
  let out = []
  for i, arg in args {
    if i > 0 {
      out.push(tok(","))
    }
    out.append(arg.tokens(level=1))
  }
  out
}

///|
fn Expr::text(e : Expr) -> String {
  print_code(e.tokens())
}

///|
fn Ty::text(t : Ty) -> String {
  print_code(t.qualifiers) + ":" + print_code(t.spec)
}

///|
fn emit_decl(a : Array[Token], ty : Ty, ds : Array[Binding]) -> Unit {
  a.append(ty.qualifiers)
  a.append(ty.spec)
  for i, d in ds {
    if i > 0 {
      a.push(tok(","))
    }
    if d.sym.name != "" {
      a.push({ ..tok(d.sym.name), separate: i == 0, })
    }
    a.append(d.suffix)
    if d.init is Some(e) {
      a.push(tok("="))
      a.append(e.tokens(level=1))
    }
  }
}

///|
fn dangling(s : Stmt) -> Bool {
  match s {
    If(_, _, None) => true
    If(_, _, Some(b)) | While(_, b) | DoWhile(_, b) | For(_, _, _, b) =>
      dangling(b)
    _ => false
  }
}

///|
fn emit_stmt(out : Array[Token], s : Stmt) -> Unit {
  match s {
    Raw(a) => {
      for t in a {
        if t.s.has_prefix("//[") {
          t.s = "//[" + strip_spaces(t.s[3:].to_owned())
        }
      }
      out.append(a)
    }
    Block([]) => out.push(tok(";"))
    Block(b) => {
      let a = []
      for v in b {
        emit_stmt(a, v)
      }
      out.push(group("{", a))
    }
    Decl(ty, ds) =>
      if !ds.is_empty() {
        emit_decl(out, ty, ds)
        out.push(tok(";"))
      }
    Eval(e) => {
      out.append(e.tokens())
      out.push(tok(";"))
    }
    Jump(k, e) => {
      out.push(tok(k))
      if e is Some(v) {
        out.append(v.tokens())
      }
      out.push(tok(";"))
    }
    If(c, y, n) => {
      out.push(tok("if"))
      out.push(group("(", c.tokens()))
      emit_stmt(out, if n is Some(_) && dangling(y) { Block([y]) } else { y })
      if n is Some(no) {
        out.push(tok("else"))
        emit_stmt(out, no)
      }
    }
    While(c, b) => {
      out.push(tok("while"))
      out.push(group("(", c.tokens()))
      emit_stmt(out, b)
    }
    DoWhile(c, b) => {
      out.push(tok("do"))
      emit_stmt(out, b)
      out.push(tok("while"))
      out.push(group("(", c.tokens()))
      out.push(tok(";"))
    }
    For(init, c, inc, b) => {
      let a = []
      if init is Some(x) {
        emit_stmt(a, x)
      }
      if a.is_empty() {
        a.push(tok(";"))
      }
      if c is Some(v) {
        a.append(v.tokens())
      }
      a.push(tok(";"))
      if inc is Some(v) {
        a.append(v.tokens())
      }
      out.push(tok("for"))
      out.push(group("(", a))
      emit_stmt(out, b)
    }
    Switch(c, cases) => {
      out.push(tok("switch"))
      out.push(group("(", c.tokens()))
      let a = []
      for (label, stmts) in cases {
        if label is Some(e) {
          a.push(tok("case"))
          a.append(e.tokens())
        } else {
          a.push(tok("default"))
        }
        a.push(tok(":"))
        for v in stmts {
          emit_stmt(a, v)
        }
      }
      out.push(group("{", a))
    }
  }
}

///|
fn program_tokens(code : Array[Top]) -> Array[Token] {
  let out = []
  for item in code {
    match item {
      Global(s) => emit_stmt(out, s)
      Fn(f) => {
        out.append(f.ret)
        out.push({ ..tok(f.name), separate: true, })
        let args = []
        for j, (t, d) in f.args {
          if j > 0 {
            args.push(tok(","))
          }
          emit_decl(
            args,
            { ..t, qualifiers: t.qualifiers.filter(q => q.s != "in"), },
            [d],
          )
        }
        out.push(group("(", args))
        out.append(f.semantics)
        let b = []
        for s in f.body.list() {
          emit_stmt(b, s)
        }
        out.push(group("{", b))
      }
    }
  }
  out
}
