// Port of Minifier/ast.fs. Identifiers are resolved afresh before each pass.

///|
priv struct Ident {
  mut name : String
  mut binding : Int32
}

///|
fn id(name : String) -> Ident {
  { name, binding: -1, }
}

///|
priv enum Expr {
  Num(String)
  Var(Ident)
  Op(String, Array[Expr])
  Call(Expr, Array[Expr])
  Dot(Expr, String)
  Index(Expr, Expr?)
  Cast(String, Expr)
  Init(Array[Expr])
  Verbatim(String)
}

///|
priv struct Binding {
  sym : Ident
  suffix : Array[Token]
  mut init : Expr?
}

///|
priv struct Ty {
  qualifiers : Array[Token]
  spec : Array[Token]
}

///|
fn Ty::has(self : Ty, s : String) -> Bool {
  self.qualifiers.any(t => t.s == s)
}

///|
fn Ty::output(self : Ty) -> Bool {
  self.has("out") || self.has("inout")
}

///|
fn Ty::external(self : Ty) -> Bool {
  self.qualifiers.any(t => {
    t.s
    is ("in" | "out" | "inout" | "attribute" | "varying" | "uniform" | "buffer")
  })
}

///|
priv enum Stmt {
  Block(Array[Stmt])
  Decl(Ty, Array[Binding])
  Eval(Expr)
  Jump(String, Expr?)
  If(Expr, Stmt, Stmt?)
  For(Stmt?, Expr?, Expr?, Stmt)
  While(Expr, Stmt)
  DoWhile(Expr, Stmt)
  Switch(Expr, Array[(Expr?, Array[Stmt])])
  Raw(Array[Token])
}

///|
priv struct Function {
  name : String
  pragma : Bool?
  ret : Array[Token]
  mut args : Array[(Ty, Binding)]
  semantics : Array[Token]
  mut body : Stmt
}

///|
priv enum Top {
  Global(Stmt)
  Fn(Function)
}

///|
fn Expr::children(self : Expr, f : (Expr) -> Expr) -> Expr {
  match self {
    Op(op, args) => Op(op, args.map(f))
    Call(c, args) => Call(f(c), args.map(f))
    Dot(e, s) => Dot(f(e), s)
    Index(e, i) => Index(f(e), i.map(f))
    Cast(s, e) => Cast(s, f(e))
    Init(args) => Init(args.map(f))
    _ => self
  }
}

///|
fn Expr::visit(self : Expr, f : (Expr) -> Unit) -> Unit {
  f(self)
  match self {
    Op(_, args) | Init(args) =>
      for v in args {
        v.visit(f)
      }
    Call(c, args) => {
      c.visit(f)
      for v in args {
        v.visit(f)
      }
    }
    Dot(e, _) | Cast(_, e) => e.visit(f)
    Index(e, i) => {
      e.visit(f)
      if i is Some(x) {
        x.visit(f)
      }
    }
    _ => ()
  }
}

///|
fn Expr::replace(self : Expr, f : (Expr) -> Expr) -> Expr {
  f(self.children(v => v.replace(f)))
}

///|
fn Stmt::exprs(self : Stmt, f : (Expr) -> Unit) -> Unit {
  match self {
    Block(stmts) =>
      for s in stmts {
        s.exprs(f)
      }
    Decl(_, ds) =>
      for d in ds {
        if d.init is Some(e) {
          f(e)
        }
      }
    Eval(e) | Jump(_, Some(e)) => f(e)
    If(c, y, n) => {
      f(c)
      y.exprs(f)
      if n is Some(s) {
        s.exprs(f)
      }
    }
    For(init, c, inc, b) => {
      if init is Some(x) {
        x.exprs(f)
      }
      if c is Some(x) {
        f(x)
      }
      if inc is Some(x) {
        f(x)
      }
      b.exprs(f)
    }
    While(c, b) | DoWhile(c, b) => {
      f(c)
      b.exprs(f)
    }
    Switch(c, cases) => {
      f(c)
      for (label, stmts) in cases {
        if label is Some(e) {
          f(e)
        }
        for s in stmts {
          s.exprs(f)
        }
      }
    }
    _ => ()
  }
}

///|
fn Stmt::list(self : Stmt) -> Array[Stmt] {
  match self {
    Block(b) => b
    _ => [self]
  }
}

///|
fn binary(op : String, a : Expr, b : Expr) -> Expr {
  Op(op, [a, b])
}

///|
fn sequence(args : Array[Expr]) -> Expr {
  let mut e = args[0]
  for j = 1; j < args.length(); j = j + 1 {
    e = binary(",", e, args[j])
  }
  e
}
