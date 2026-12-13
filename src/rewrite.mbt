// GLSL rewrites adapted from Shader Minifier's rewriter.fs and inlining.fs.

///|
fn swizzle(s : String, fields : FieldNames) -> String? {
  if s.length() == 0 || s.length() > 4 {
    return None
  }
  let target = match fields {
    XYZW => "xyzw"
    RGBA => "rgba"
    STPQ => "stpq"
  }
  for alphabet in ["xyzw", "rgba", "stpq"] {
    let mut result = ""
    for c in s {
      if alphabet.find(c.to_string()) is Some(i) {
        result += target[i:i + 1].to_owned()
      } else {
        break
      }
    }
    if result.length() == s.length() {
      return Some(result)
    }
  }
  None
}

///|
fn vector(s : String) -> Bool {
  s is ("vec2" | "vec3" | "vec4")
}

///|
fn precedence(op : String) -> Int32 {
  match op {
    "," => 0
    "="
    | "+="
    | "-="
    | "*="
    | "/="
    | "%="
    | "<<="
    | ">>="
    | "&="
    | "^="
    | "|=" => 1
    "?" | ":" => 2
    "||" => 3
    "^^" => 4
    "&&" => 5
    "|" => 6
    "^" => 7
    "&" => 8
    "==" | "!=" => 9
    "<" | ">" | "<=" | ">=" => 10
    "<<" | ">>" => 11
    "+" | "-" => 12
    "*" | "/" | "%" => 13
    _ => 100
  }
}

///|
fn angle(s : String) -> Int32 {
  if s.length() < 10 || !number(s) {
    return 0
  }
  let x = @string.parse_double(s) catch { _ => return 0 }
  if x >= 3.141592645 && x < 3.141592655 {
    2
  } else if x >= 6.283185305 && x < 6.283185315 {
    4
  } else if x >= 1.570796325 && x < 1.570796335 {
    1
  } else {
    0
  }
}

///|
/// As in reorderFunctions, emit the first remaining function with all callees defined.
fn reorder(code : Array[Top]) -> Unit raise ParseError {
  let declarations : Map[String, Bool] = Map([])
  for top in code {
    if top is Fn(f) {
      declarations[proto(f.name, f.args.length())] = true
    }
  }
  let nodes : Array[(Function, Map[String, Bool])] = []
  for top in code {
    guard top is Fn(f) else { continue }
    let edges : Map[String, Bool] = Map([])
    f.body.exprs(fn(e) {
      e.visit(fn(x) {
        if x is Call(Var(v), args) {
          let key = proto(v.name, args.length())
          if declarations.contains(key) {
            edges[key] = true
          }
        }
      })
    })
    nodes.push((f, edges))
  }
  code.retain(t => t is Global(_))
  while !nodes.is_empty() {
    guard nodes.search_by(n => n.1.is_empty()) is Some(idx) else {
      raise ParseError("Cannot reorder recursive functions")
    }
    let f = nodes.remove(idx).0
    code.push(Fn(f))
    let key = proto(f.name, f.args.length())
    for (_, edges) in nodes {
      edges.remove(key)
    }
  }
}

///|
fn macro_name(s : String) -> String {
  if !s.has_prefix("#define ") {
    return ""
  }
  let rest = s[8:].trim_start()
  let mut n = 0
  for c in rest {
    if !word(c) && !c.is_ascii_digit() {
      break
    }
    n += c.to_string().length()
  }
  rest[:n].to_owned()
}

///|
fn strip_spaces(s : String) -> String {
  let out = StringBuilder()
  let mut last = '\n'
  let mut space = false
  for c in s {
    if c == '\n' {
      if last != '\n' {
        out.write_char(c)
      }
      last = c
      space = false
    } else if c.is_ascii_whitespace() {
      space = true
    } else {
      if space &&
        (word(c) || c.is_ascii_digit()) &&
        (word(last) || last.is_ascii_digit()) {
        out.write_char(' ')
      }
      out.write_char(c)
      last = c
      space = false
    }
  }
  out.to_string()
}

///|
fn clean_directive(t : Token) -> Unit {
  if !t.s.has_prefix("#") {
    return
  }
  let mut s = t.s
  if s.has_prefix("# ") {
    s = "#" + s[1:].trim_start().to_owned()
  }
  let name = macro_name(s)
  if name != "" {
    let value = s[8:].trim_start()[name.length():]
    t.s = "#define " +
      name +
      (if value.trim() != "" &&
        (value.has_prefix(" ") || value.has_prefix("\t")) {
        " "
      } else {
        ""
      }) +
      strip_spaces(value.to_owned())
  } else {
    t.s = strip_spaces(s)
  }
}
