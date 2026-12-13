// Minifier/parse.fs. Groups in the lexer retain the delimiters, not their precedence.

///|
priv struct Parser {
  a : Array[Token]
  mut i : Int32
}

///|
fn parser(a : Array[Token]) -> Parser {
  { a, i: 0, }
}

///|
fn Parser::peek(p : Parser, n~ : Int32 = 0) -> String {
  if p.i + n < p.a.length() {
    p.a[p.i + n].s
  } else {
    ""
  }
}

///|
fn Parser::take(p : Parser) -> Token raise ParseError {
  if p.i >= p.a.length() {
    raise ParseError("Unexpected end of input")
  }
  let t = p.a[p.i]
  p.i += 1
  t
}

///|
fn Parser::accept(p : Parser, s : String) -> Bool {
  if p.peek() != s {
    return false
  }
  p.i += 1
  true
}

///|
fn Parser::expect(p : Parser, s : String) -> Unit raise ParseError {
  if !p.accept(s) {
    raise ParseError("Expected " + s + " before " + p.peek())
  }
}

///|
fn Parser::finish(p : Parser) -> Unit raise ParseError {
  if p.peek() != "" {
    raise ParseError("Unexpected token " + p.peek())
  }
}

///|
fn argument_list(t : Token) -> Array[Expr] raise ParseError {
  let p = parser(t.items)
  let args = []
  while p.peek() != "" {
    args.push(p.expr(1))
    if !p.accept(",") {
      break
    }
    if p.peek() == "" && t.s != "{" {
      raise ParseError("Missing argument")
    }
  }
  p.finish()
  args
}

///|
fn expression(a : Array[Token]) -> Expr raise ParseError {
  let p = parser(a)
  let e = p.expr(0)
  p.finish()
  e
}

///|
fn Parser::expr(
  p : Parser,
  min_prec : Int32,
  depth~ : Int32 = 0,
) -> Expr raise ParseError {
  if depth > 256 {
    raise ParseError("Expression nesting limit exceeded")
  }
  let first = p.take()
  let mut e : Expr = match first.s {
    "++" | "--" | "+" | "-" | "~" | "!" =>
      Op(first.s, [p.expr(14, depth=depth + 1)])
    "(" if first.items.length() == 1 &&
      ident(first.items[0].s) &&
      (ident(p.peek()) || number(p.peek()) || p.peek() == "(") =>
      Cast(first.items[0].s, p.expr(14, depth=depth + 1))
    "(" => expression(first.items)
    "{" => Init(argument_list(first))
    s if s.has_prefix("//[") => Verbatim(s)
    s if number(s) => Num(s)
    s if ident(s) => Var(id(s))
    _ => raise ParseError("Expected expression before " + first.s)
  }
  while p.peek() != "" {
    let op = p.peek()
    match op {
      "(" => e = Call(e, argument_list(p.take()))
      "[" => {
        let b = p.take().items
        e = Index(e, if b.is_empty() { None } else { Some(expression(b)) })
      }
      "." => {
        p.i += 1
        let s = p.take().s
        if !ident(s) {
          raise ParseError("Expected field")
        }
        e = Dot(e, s)
      }
      "++" | "--" => {
        p.i += 1
        e = Op("$" + op, [e])
      }
      "?" if min_prec <= 2 => {
        p.i += 1
        let yes = p.expr(0, depth=depth + 1)
        p.expect(":")
        let no = p.expr(1, depth=depth + 1)
        e = Op("?:", [e, yes, no])
      }
      "?" | ":" => break
      _ => {
        let level = precedence(op)
        if level < min_prec || level == 100 {
          break
        }
        p.i += 1
        let rhs = p.expr(
          if level == 1 {
            1
          } else {
            level + 1
          },
          depth=depth + 1,
        )
        e = binary(op, e, rhs)
      }
    }
  }
  e
}

///|
fn qualifier(s : String) -> Bool {
  s
  is ("triangleadj"
  | "triangle"
  | "lineadj"
  | "point"
  | "uniform"
  | "in"
  | "out"
  | "inout"
  | "const"
  | "attribute"
  | "varying"
  | "centroid"
  | "patch"
  | "sample"
  | "flat"
  | "smooth"
  | "noperspective"
  | "invariant"
  | "precise"
  | "highp"
  | "mediump"
  | "lowp"
  | "coherent"
  | "volatile"
  | "restrict"
  | "readonly"
  | "writeonly"
  | "buffer"
  | "shared"
  | "static"
  | "groupshared"
  | "extern"
  | "row_major"
  | "column_major"
  | "linear"
  | "nointerpolation"
  | "layout")
}

///|
fn Parser::ty(p : Parser) -> Ty raise ParseError {
  let start = p.i
  while qualifier(p.peek()) {
    let q = p.take()
    if q.s == "layout" {
      p.expect("(")
    }
  }
  let k = p.i
  let name = p.take().s
  if !ident(name) {
    raise ParseError("Missing type before " + name)
  }
  if name == "struct" && ident(p.peek()) {
    p.i += 1
  }
  if p.peek() == "<" {
    let mut level = 0
    while p.peek() != "" {
      match p.take().s {
        "<" => level += 1
        ">" => level -= 1
        ">>" => level -= 2
        _ => ()
      }
      if level <= 0 {
        break
      }
    }
    if level != 0 {
      raise ParseError("Unclosed template arguments")
    }
  }
  if p.peek() == "{" {
    p.i += 1
  }
  while p.accept("[") {

  }
  { qualifiers: p.a[start:k].to_owned(), spec: p.a[k:p.i].to_owned(), }
}

///|
fn Parser::binding(
  p : Parser,
  parameter~ : Bool = false,
) -> Binding raise ParseError {
  let name = if parameter && (p.peek() == "" || p.peek() == ",") {
    ""
  } else {
    p.take().s
  }
  if name != "" && !ident(name) {
    raise ParseError("Expected identifier before " + name)
  }
  let begin = p.i
  while p.accept("[") {

  }
  if p.accept(":") {
    while !(p.peek() is ("" | "," | ";" | "=")) {
      p.i += 1
    }
  }
  let suffix = p.a[begin:p.i].to_owned()
  let init = if p.accept("=") { Some(p.expr(1)) } else { None }
  { sym: id(name), suffix, init, }
}

///|
fn Parser::declaration(p : Parser) -> Stmt raise ParseError {
  let ty = p.ty()
  let vars = [p.binding()]
  while p.accept(",") {
    vars.push(p.binding())
  }
  p.expect(";")
  Decl(ty, vars)
}

///|
fn Parser::simple(p : Parser) -> Stmt raise ParseError {
  if p.accept(";") {
    return Block([])
  }
  let s = p.peek()
  let next = p.peek(n=1)
  if qualifier(s) ||
    s == "struct" ||
    (ident(s) && (ident(next) || next == "[" || next == "<")) {
    let mark = p.i
    try p.declaration() catch {
      _ => p.i = mark
    } noraise {
      d => return d
    }
  }
  let e = p.expr(0)
  p.expect(";")
  Eval(e)
}

///|
fn Parser::condition(p : Parser) -> Expr raise ParseError {
  let t = p.take()
  if t.s != "(" {
    raise ParseError("Expected parenthesized condition")
  }
  expression(t.items)
}

///|
fn Parser::stmt(p : Parser, depth~ : Int32 = 0) -> Stmt raise ParseError {
  if depth > 256 {
    raise ParseError("Statement nesting limit exceeded")
  }
  match p.peek() {
    "{" => Block(parser(p.take().items).stmts())
    "if" => {
      p.i += 1
      let c = p.condition()
      let y = p.stmt(depth=depth + 1)
      If(
        c,
        y,
        if p.accept("else") {
          Some(p.stmt(depth=depth + 1))
        } else {
          None
        },
      )
    }
    "while" => {
      p.i += 1
      While(p.condition(), p.stmt(depth=depth + 1))
    }
    "do" => {
      p.i += 1
      let b = p.stmt(depth=depth + 1)
      p.expect("while")
      let c = p.condition()
      p.expect(";")
      DoWhile(c, b)
    }
    "for" => {
      p.i += 1
      let header = p.take()
      if header.s != "(" {
        raise ParseError("Missing for header")
      }
      let h = parser(header.items)
      let init = if h.accept(";") { None } else { Some(h.simple()) }
      let c = if h.peek() == ";" { None } else { Some(h.expr(0)) }
      h.expect(";")
      let step = if h.peek() == "" { None } else { Some(h.expr(0)) }
      h.finish()
      For(init, c, step, p.stmt(depth=depth + 1))
    }
    "switch" => {
      p.i += 1
      let c = p.condition()
      let t = p.take()
      if t.s != "{" {
        raise ParseError("Expected switch body")
      }
      let b = parser(t.items)
      let cases = []
      while b.peek() != "" {
        let label = if b.accept("case") {
          Some(b.expr(0))
        } else {
          b.expect("default")
          None
        }
        b.expect(":")
        let items = []
        while !(b.peek() is ("case" | "default" | "")) {
          items.push(b.stmt())
        }
        cases.push((label, items))
      }
      Switch(c, cases)
    }
    "return" | "continue" | "break" | "discard" => {
      let kw = p.take().s
      let e = if p.peek() == ";" { None } else { Some(p.expr(0)) }
      p.expect(";")
      Jump(kw, e)
    }
    s if s.has_prefix("#") || s.has_prefix("//[") || s == "[" => Raw([p.take()])
    _ => p.simple()
  }
}

///|
fn Parser::stmts(p : Parser) -> Array[Stmt] raise ParseError {
  let stmts = []
  while p.peek() != "" {
    stmts.push(p.stmt())
  }
  stmts
}

///|
fn parse_args(a : Array[Token]) -> Array[(Ty, Binding)] raise ParseError {
  if a.length() == 1 && a[0].s == "void" {
    return []
  }
  let p = parser(a)
  let args = []
  while p.peek() != "" {
    let t = p.ty()
    args.push((t, p.binding(parameter=true)))
    if !p.accept(",") {
      break
    }
  }
  p.finish()
  args
}

///|
fn parse_program(ts : Array[Token]) -> Array[Top] raise ParseError {
  let p = parser(ts)
  let code = []
  let mut forward = false
  let mut pragma : Bool? = None
  while p.peek() != "" {
    let start = p.i
    if p.peek().has_prefix("#") || p.peek().has_prefix("//[") || p.peek() == "[" {
      let directive = p.peek().to_lower().replace_all(old=" ", new="")
      if directive is ("#pragmafunctioninline" | "#pragmafunctionnoinline") {
        pragma = Some(directive == "#pragmafunctioninline")
        p.i += 1
        continue
      }
      code.push(Global(Raw([p.take()])))
      continue
    }
    if p.accept(";") {
      continue
    }
    if p.accept("template") {
      while !(p.peek() is ("" | ">" | ">>")) {
        p.i += 1
      }
      ignore(p.take())
      code.push(Global(Raw(ts[start:p.i].to_owned())))
      continue
    }
    while !(p.peek() is (";" | "{" | "")) {
      p.i += 1
    }
    if p.peek() == "" {
      raise ParseError("Expected ; or function body after " + ts[start].s)
    }
    let mut k = start + 2
    while k < p.i && !(ts[k].s is ("(" | "=")) {
      k += 1
    }
    if k < p.i &&
      ts[k].s == "(" &&
      ident(ts[k - 1].s) &&
      ts[k - 1].s != "register" &&
      (k + 1 == p.i || ts[k + 1].s == ":") &&
      ts[start].s != "layout" &&
      ts[start].s != "cbuffer" {
      let ret = ts[start:k - 1].to_owned()
      let return_type = parser(ret)
      ignore(return_type.ty())
      return_type.finish()
      if p.accept(";") {
        forward = true
        continue
      }
      let body = Block(parser(p.take().items).stmts())
      code.push(
        Fn({
          pragma,
          name: ts[k - 1].s,
          ret,
          args: parse_args(ts[k].items),
          semantics: ts[k + 1:p.i - 1].to_owned(),
          body,
        }),
      )
      pragma = None
      continue
    }
    if p.peek() == "{" {
      // The upstream GLSL interface block production expects a semicolon after the body.
      if ident(p.peek(n=1)) &&
        ts[start].s != "cbuffer" &&
        !ts[start:p.i].any(t => t.s is ("struct" | "=")) {
        let header = parser(ts[start:p.i].to_owned())
        let is_interface = header.ty().external() catch { _ => false }
        if is_interface {
          raise ParseError("Interface block instance names are not supported")
        }
      }
      p.i += 1
      if ts[start].s == "cbuffer" {
        ignore(p.accept(";"))
      } else {
        while !(p.peek() is ("" | ";")) {
          p.i += 1
        }
        p.expect(";")
      }
    } else {
      p.i += 1
    }
    let part = ts[start:p.i].to_owned()
    if part is [kw, body, end] &&
      kw.s == "struct" &&
      body.s == "{" &&
      end.s == ";" {
      continue
    }
    let d = if ts[start].s is ("precision" | "cbuffer") ||
      (
        ts[start].s != "struct" &&
        part.any(t => t.s == "{") &&
        !part.any(t => t.s == "=")
      ) {
      Raw(part)
    } else {
      parser(part).declaration() catch {
        _ => Raw(part)
      }
    }
    code.push(Global(d))
  }
  if forward {
    reorder(code)
  }
  code
}
