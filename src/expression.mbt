// Expression rules from Minifier/rewriter.fs and typer.fs.

///|
fn literal(s : String) -> (String, String) {
  let mut end = s.length()
  while end > 0 && s[end - 1] is ('u' | 'U' | 'f' | 'F' | 'l' | 'L') {
    end -= 1
  }
  (s[:end].to_owned(), s[end:].to_owned())
}

///|
fn fold(x : String, op : String, y : String) -> Expr? {
  let (left, suffix) = literal(x)
  let (right, other) = literal(y)
  let a = @string.parse_double(left) catch { _ => return None }
  let b = @string.parse_double(right) catch { _ => return None }
  let cmp = match op {
    "<" => Some(a < b)
    ">" => Some(a > b)
    "==" => Some(a == b)
    "!=" => Some(a != b)
    "<=" => Some(a <= b)
    ">=" => Some(a >= b)
    _ => None
  }
  if cmp is Some(v) {
    return Some(Var(id(v.to_string())))
  }
  if suffix != other {
    return None
  }
  if !left.contains_any(chars=".Ee") && !right.contains_any(chars=".Ee") {
    let i = @string.parse_int64(left) catch { _ => return None }
    let j = @string.parse_int64(right) catch { _ => return None }
    let r = match op {
      "+" => i + j
      "-" => i - j
      "*" => i * j
      "/" if j != 0 && j != -1 => i / j
      "%" if j != 0 && j != -1 => i % j
      _ => return None
    }
    return Some(Num(r.to_string() + suffix))
  }
  if (op == "+" || op == "-" || op == "*" || (op == "/" && b != 0.0)) &&
    !left.contains_any(chars="Ee") &&
    !right.contains_any(chars="Ee") &&
    left.length() + right.length() < 18 {
    fn places(s : String) -> Int32 {
      if s.find(".") is Some(i) {
        s.length() - i - 1
      } else {
        0
      }
    }
    let p = places(left)
    let q = places(right)
    let scale = if op == "*" { p + q } else if p > q { p } else { q }
    fn scaled(s : String, n : Int32) -> Int64? {
      let digits = s.replace_all(old=".", new="") +
        "0".repeat(if op == "*" { 0 } else { scale - n })
      Some(@string.parse_int64(digits) catch { _ => return None })
    }
    if scaled(left, p) is Some(i) && scaled(right, q) is Some(j) {
      if op == "/" {
        let r = i.to_double() / j.to_double()
        let raw = r.abs().to_string()
        let result = (if r < 0.0 { "-" } else { "" }) +
          decimal(if raw.contains_any(chars=".Ee") { raw } else { raw + "." }) +
          suffix
        return if result.length() >= x.length() + y.length() + 1 {
          None
        } else {
          Some(Num(result))
        }
      }
      let value = if op == "+" {
        i + j
      } else if op == "-" {
        i - j
      } else {
        i * j
      }
      let digits = "0".repeat(scale + 1) + value.abs().to_string()
      let dot = digits.length() - scale
      return Some(
        Num(
          (if value < 0 { "-" } else { "" }) +
          decimal(digits[:dot].to_owned() + "." + digits[dot:].to_owned()) +
          suffix,
        ),
      )
    }
  }
  let r = match op {
    "+" => a + b
    "-" => a - b
    "*" => a * b
    "/" if b != 0.0 => a / b
    _ => return None
  }
  if !r.is_finite() {
    return None
  }
  let raw = r.abs().to_string()
  let result = (if r < 0.0 { "-" } else { "" }) +
    decimal(if raw.contains_any(chars=".Ee") { raw } else { raw + "." }) +
    suffix
  if op == "/" && result.length() >= x.length() + y.length() + 1 {
    None
  } else {
    Some(Num(result))
  }
}

///|
fn Analysis::type_of(a : Analysis, e : Expr) -> String {
  match e {
    Num(s) =>
      if s.contains_any(chars=".Ee") {
        if s.has_suffix("lf") || s.has_suffix("LF") {
          "double"
        } else {
          "float"
        }
      } else if s.contains_any(chars="uU") {
        "uint"
      } else {
        "int"
      }
    Var(v) if v.binding >= 0 => print_code(a.vars[v.binding].ty.spec)
    Dot(x, s) if vector(a.type_of(x)) && swizzle(s, XYZW) is Some(_) =>
      if s.length() == 1 {
        "float"
      } else {
        "vec" + s.length().to_string()
      }
    Op(",", [_, x]) | Op("+" | "-", [x]) => a.type_of(x)
    Op("?:", [_, x, y]) if a.type_of(x) == a.type_of(y) => a.type_of(x)
    Op("+" | "-" | "*" | "/", [x, y]) => {
      let l = a.type_of(x)
      let r = a.type_of(y)
      if l == r {
        l
      } else if scalar(l) && scalar(r) {
        if l == "double" || r == "double" {
          "double"
        } else if l == "float" || r == "float" {
          "float"
        } else {
          "uint"
        }
      } else if scalar(l) && vector(r) {
        r
      } else if scalar(r) && vector(l) {
        l
      } else {
        ""
      }
    }
    Call(Var(f), args) => {
      if a.resolve_call(f.name, args.length()) is Some(g) {
        return g.def.ret.last().unwrap().s
      }
      if builtin_type(f.name) || a.structs.contains(f.name) {
        return f.name
      }
      match f.name {
        "dot" | "length" | "distance" => "float"
        "texture"
        | "texture2D"
        | "texelFetch"
        | "textureLod"
        | "textureLodOffset" =>
          if args.length() > 0 &&
            a.type_of(args[0]).has_prefix("sampler") &&
            !a.type_of(args[0]).contains("Shadow") {
            "vec4"
          } else {
            ""
          }
        "max" | "min" | "sign" | "abs" | "clamp" if args.length() > 0 =>
          a.type_of(args[0])
        "smoothstep" | "step" if args.length() > 0 =>
          a.type_of(args.last().unwrap())
        _ if builtin_pure(f.name) && args.length() > 0 => {
          let t = a.type_of(args[0])
          if t == "float" || t == "double" || vector(t) {
            t
          } else {
            ""
          }
        }
        _ => ""
      }
    }
    _ => ""
  }
}

///|
fn scalar(s : String) -> Bool {
  s is ("float" | "int" | "uint" | "double")
}

///|
fn Analysis::commutes(a : Analysis, x : Expr, y : Expr) -> Bool {
  let l = a.type_of(x)
  let r = a.type_of(y)
  scalar(l) || scalar(r) || (vector(l) && vector(r))
}

///|
fn vec_size(s : String) -> Int32 {
  if s == "vec2" {
    2
  } else if s == "vec3" {
    3
  } else {
    4
  }
}

///|
fn Analysis::simplify_vec(a : Analysis, f : Ident, args : Array[Expr]) -> Expr {
  let n = vec_size(f.name)
  let out : Array[Expr] = []
  for e in args {
    if e is Dot(Var(v), s) &&
      out.last() is Some(Dot(Var(w), t)) &&
      v.name == w.name &&
      swizzle(s, XYZW) is Some(_) &&
      swizzle(t, XYZW) is Some(_) {
      out[out.length() - 1] = Dot(Var(w), t + s)
      continue
    }
    if a.second && e is Num(s) && s.contains_any(chars=".Ee") {
      let x = @string.parse_double(literal(s).0) catch {
        _ => {
          out.push(e)
          continue
        }
      }
      if x.abs() <= 2147483647.0 &&
        x.to_int().to_double() == x &&
        x.to_int().to_string().length() <= s.length() {
        out.push(Num(x.to_int().to_string()))
        continue
      }
    }
    out.push(e)
  }
  if out.length() == n &&
    out.all(x => {
      !(x is (Call(_, _) | Op(_, _))) &&
      a.pure_expr(x) &&
      x.text() == out[0].text()
    }) {
    return Call(Var(f), [out[0]])
  }
  if out.last() is Some(Dot(x, s)) &&
    swizzle(s, XYZW) is Some(t) &&
    ((t == "x" && out.length() == n) || t is ("xy" | "xyz" | "xyzw")) {
    out[out.length() - 1] = x
  }
  Call(Var(f), out)
}

///|
fn flipped(op : String) -> String {
  match op {
    "+" => "-"
    "-" => "+"
    _ => op
  }
}

///|
fn Analysis::simplify(a : Analysis, e : Expr) -> Expr {
  match e {
    Num(s) if angle(s) != 0 => {
      let acos : Expr = Call(Var(id("acos")), [
        Num(if angle(s) == 1 { "0." } else { "-1." }),
      ])
      if angle(s) == 4 {
        binary("*", Num("2."), acos)
      } else {
        acos
      }
    }
    Op("+", [x]) | Op("-", [Op("-", [x])]) => x
    Op("-", [Num(s)]) =>
      Num(
        if s.has_prefix("-") {
          s[1:].to_owned()
        } else if s == "0" || s == "0." {
          s
        } else {
          "-" + s
        },
      )
    Op(op, [Num(x), Num(y)]) => fold(x, op, y).unwrap_or(e)
    Op(op, [x, Op("-", [y])]) if op is ("+" | "-") => binary(flipped(op), x, y)
    Op(op, [x, Num(s)]) if s.has_prefix("-") && op is ("+" | "-") =>
      binary(flipped(op), x, Num(s[1:].to_owned()))
    Op("?:", [c, x, y]) if truth(c) is Some(yes) => if yes { x } else { y }
    Op(op, [c, x]) if op is ("&&" | "||") && truth(c) is Some(yes) =>
      if yes == (op == "&&") {
        x
      } else {
        Var(id(yes.to_string()))
      }
    Op(op, [x, c]) if (op == "&&" && truth(c) == Some(true)) ||
      (op == "||" && truth(c) == Some(false)) => x
    Op("*" | "/", [x, Num("1" | "1.")])
    | Op("*", [Num("1" | "1."), x])
    | Op("+" | "-", [x, Num("0" | "0.")])
    | Op("+", [Num("0" | "0."), x]) => x
    Op("-", [Num("0" | "0."), x]) => Op("-", [x])
    Op(",", [x, Op(",", [y, z])]) => binary(",", binary(",", x, y), z)
    Op("*", [x, Op("*", [y, z])]) if !(x is Op(_, _)) &&
      a.pure_expr(e) &&
      a.commutes(x, binary("*", y, z)) => binary("*", binary("*", y, z), x)
    Op(op, [x, Op(inner, [y, z])]) if inner is ("+" | "-") &&
      (op == "-" || (op == "+" && !(x is Op(_, _)))) =>
      binary(
        if op == "-" {
          flipped(inner)
        } else {
          inner
        },
        binary(op, x, y),
        z,
      )
    Op("-", [Op(op, [x, y])]) if op is ("+" | "-" | "*" | "/") =>
      binary(flipped(op), Op("-", [x]), y)
    Op("=", [Var(x), Var(y)]) if x.name == y.name => Var(y)
    Op("=", [Var(x), Op(op, [Var(y), z])]) if x.name == y.name &&
      precedence(op + "=") == 1 => binary(op + "=", Var(x), z)
    Op("=", [Var(x), Op(op, [z, Var(y)])]) if x.binding >= 0 &&
      x.name == y.name &&
      (op is ("+" | "&" | "^" | "|") || (op == "*" && a.commutes(Var(x), z))) =>
      binary(op + "=", Var(x), z)
    Call(Var(f), [x, y]) if f.name == "distance" =>
      Call(Var(id("length")), [binary("-", x, y)])
    Call(Var(f), [x, Num("1" | "1.")]) if f.name == "pow" => x
    Call(Var(f), args) if vector(f.name) => a.simplify_vec(f, args)
    Call(Dot(Var(v), "length"), []) if v.binding >= 0 &&
      a.vars[v.binding].ty.spec is [_, t] &&
      t.s == "[" &&
      t.items is [n] &&
      number(n.s) => Num(n.s)
    Dot(x, _) if a.structs.contains(a.type_of(x)) ||
      a.type_of(x).has_prefix("struct{") => e
    Dot(x, s) if swizzle(s, XYZW) is Some(field) => {
      if x is Call(Var(f), args) &&
        vector(f.name) &&
        args.length() == vec_size(f.name) &&
        args.all(z => a.pure_expr(z)) {
        let selected : Array[Expr] = []
        for c in field {
          let idx = "xyzw".find(c.to_string()).unwrap()
          if idx >= args.length() ||
            (
              selected.any(z => physical_equal(z, args[idx])) &&
              !(args[idx] is (Var(_) | Num(_)))
            ) {
            break
          }
          selected.push(args[idx])
        }
        if selected.length() == field.length() {
          if selected.length() > 1 {
            return Call(
              Var(id("vec" + selected.length().to_string())),
              selected,
            )
          }
          if a.type_of(selected[0]) == "float" {
            return selected[0]
          }
        }
      }
      Dot(x, swizzle(s, a.options.field_names).unwrap_or(s))
    }
    _ => e
  }
}

///|
fn truth(e : Expr) -> Bool? {
  match e {
    Var(v) if v.name is ("true" | "false") => Some(v.name == "true")
    Num(s) =>
      Some(
        (@string.parse_double(literal(s).0) catch { _ => return None }) != 0.0,
      )
    _ => None
  }
}
