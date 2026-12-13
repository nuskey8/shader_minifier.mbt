// Adapted from Shader Minifier's preprocessor.fs (Apache-2.0).

///|
priv struct Macro {
  params : Array[String]?
  body : Array[Token]
}

///|
priv struct Conditional {
  parent : Bool
  mut taken : Bool
  mut emitted : Bool
  mut otherwise : Bool
}

///|
fn expand_macros(
  tokens : Array[Token],
  macros : Map[String, Macro],
  keep : Array[String],
) -> Array[Token] raise ParseError {
  let mut budget = 1000000
  fn expand(
    input : Array[Token],
    disabled : Array[String],
    level : Int32,
  ) -> Array[Token] raise ParseError {
    if level > 128 {
      raise ParseError("Macro argument nesting limit exceeded")
    }
    let pending : Array[(Token, Array[String])] = []
    fn push(a : Array[Token], hidden : Array[String]) {
      for i = a.length() - 1; i >= 0; i = i - 1 {
        pending.push((a[i], hidden))
      }
    }
    push(input, disabled)
    let out = []
    while pending.pop() is Some((t, hidden)) {
      let name = t.s
      guard macros.get(name) is Some(m) &&
        !hidden.contains(name) &&
        !keep.contains(name) else {
        out.push(t)
        continue
      }
      budget -= m.body.length() + 1
      if budget < 0 || hidden.length() >= 128 {
        raise ParseError("Macro expansion limit exceeded")
      }
      let mut body = m.body
      if m.params is Some(params) {
        if pending.is_empty() || pending.last().unwrap().0.s != "(" {
          out.push(t)
          continue
        }
        ignore(pending.pop())
        let args : Array[Array[Token]] = [[]]
        let mut depth = 1
        while pending.pop() is Some((v, _)) {
          if v.s == "(" {
            depth += 1
          }
          if v.s == ")" {
            depth -= 1
            if depth == 0 {
              break
            }
          }
          if v.s == "," && depth == 1 {
            args.push([])
          } else {
            args.last().unwrap().push(v)
          }
        }
        if params.is_empty() && args.length() == 1 && args[0].is_empty() {
          args.clear()
        }
        if depth != 0 || params.length() != args.length() {
          raise ParseError("Invalid macro arguments for " + name)
        }
        for j, arg in args {
          args[j] = expand(arg, hidden, level + 1)
        }
        body = []
        for v in m.body {
          if params.search(v.s) is Some(idx) {
            budget -= args[idx].length()
            if budget < 0 {
              raise ParseError("Macro expansion limit exceeded")
            }
            body.append(args[idx])
          } else {
            body.push(v)
          }
        }
      }
      let next = hidden.copy()
      next.push(name)
      push(body, next)
    }
    out
  }
  expand(tokens, [], 0)
}

///|
fn pp_op(lhs : Int32?, op : String, rhs : Int32?) -> Int32? {
  if op == "&&" && (lhs == Some(0) || rhs == Some(0)) {
    return Some(0)
  }
  if op == "||" && ((lhs is Some(l) && l != 0) || (rhs is Some(r) && r != 0)) {
    return Some(1)
  }
  guard lhs is Some(a) && rhs is Some(b) else { return None }
  fn bit(b : Bool) -> Int32 {
    if b {
      1
    } else {
      0
    }
  }
  Some(
    match op {
      "+" => a + b
      "-" => a - b
      "*" => a * b
      "/" if b != 0 => a / b
      "%" if b != 0 => a % b
      "<<" => a << b
      ">>" => a >> b
      "^" => a ^ b
      "&" => a & b
      "|" => a | b
      "==" => bit(a == b)
      "!=" => bit(a != b)
      "<" => bit(a < b)
      ">" => bit(a > b)
      "<=" => bit(a <= b)
      ">=" => bit(a >= b)
      "&&" => 1
      "||" => 0
      _ => return None
    },
  )
}

///|
fn pp_eval(
  a : Array[Token],
  unknown : Map[String, Bool],
) -> Int32? raise ParseError {
  let mut pos = 0
  fn expr(min_prec : Int32, depth : Int32) -> Int32? raise ParseError {
    if pos >= a.length() || depth > 256 {
      raise ParseError("Invalid #if expression")
    }
    let t = a[pos]
    pos += 1
    let mut value = match t.s {
      "(" => pp_eval(t.items, unknown)
      "-" | "+" | "!" | "~" => {
        let v = expr(14, depth + 1)
        v.map(n => {
          match t.s {
            "-" => -n
            "!" => if n == 0 { 1 } else { 0 }
            "~" => n.lnot()
            _ => n
          }
        })
      }
      s if ident(s) =>
        if s.has_prefix("GL_") || s.has_prefix("__") || unknown.contains(s) {
          None
        } else {
          Some(0)
        }
      s =>
        Some(
          @string.parse_int(s.trim_end(chars="uUlL")) catch {
            _ => raise ParseError("Invalid #if number " + s)
          },
        )
    }
    while pos < a.length() {
      let op = a[pos].s
      let p = precedence(op)
      if p < min_prec || op == ":" || p == 100 {
        break
      }
      pos += 1
      let right = expr(if op == "?" { 2 } else { p + 1 }, depth + 1)
      if op == "?" {
        if pos >= a.length() || a[pos].s != ":" {
          raise ParseError("Missing : in #if")
        }
        pos += 1
        let other = expr(2, depth + 1)
        value = match value {
          Some(0) => other
          Some(_) => right
          None => None
        }
      } else {
        value = pp_op(value, op, right)
      }
    }
    value
  }
  let value = expr(2, 0)
  if pos != a.length() {
    raise ParseError("Unexpected token in #if")
  }
  value
}

///|
fn preprocess(src : String, options : Options) -> String raise ParseError {
  let source = src
    .replace_all(old="\\\r\n", new="")
    .replace_all(old="\\\n", new="")
  let input = lex(source, flat=true)
  let keep = options.preprocess_no_expand.copy()
  fn run() -> String raise ParseError {
    let macros : Map[String, Macro] = Map([])
    let unknown : Map[String, Bool] = Map([])
    let stack : Array[Conditional] = []
    let result : Array[Token] = []
    let mut live = true
    for d in options.defines {
      let (name, v) = match d.split_once("=") {
        Some((n, v)) => (n.to_owned(), v.to_owned())
        None => (d, "1")
      }
      macros[name] = { params: None, body: lex(v, flat=true), }
    }
    fn defined(name : String) -> Bool? {
      if macros.contains(name) {
        Some(true)
      } else if name.has_prefix("GL_") ||
        name.has_prefix("__") ||
        unknown.contains(name) {
        None
      } else {
        Some(false)
      }
    }
    fn condition(rest : Array[Token]) -> (Bool?, String) raise ParseError {
      let parts = []
      let mut i = 0
      while i < rest.length() {
        if rest[i].s != "defined" {
          parts.push(rest[i])
          i += 1
          continue
        }
        i += 1
        let paren = i < rest.length() && rest[i].s == "("
        if paren {
          i += 1
        }
        if i >= rest.length() || !ident(rest[i].s) {
          raise ParseError("Expected identifier after defined")
        }
        let name = rest[i].s
        i += 1
        if paren {
          if i >= rest.length() || rest[i].s != ")" {
            raise ParseError("Missing ) after defined")
          }
          i += 1
        }
        match defined(name) {
          Some(b) => parts.push(tok(if b { "1" } else { "0" }))
          None => parts.push(tok(name))
        }
      }
      let text = print_code(expand_macros(parts, macros, []), flat=true)
      let value = pp_eval(lex(text), unknown)
      (
        value.map(v => v != 0),
        print_code(expand_macros(rest, macros, keep), flat=true),
      )
    }
    let mut pos = 0
    while pos < input.length() {
      let start = pos
      while pos < input.length() && !input[pos].s.has_prefix("#") {
        pos += 1
      }
      if live && pos > start {
        result.append(expand_macros(input[start:pos].to_owned(), macros, keep))
      }
      if pos == input.length() {
        break
      }
      let raw = input[pos].s
      pos += 1
      let line = lex(raw[1:].to_owned(), flat=true)
      if line.is_empty() {
        continue
      }
      let cmd = line[0].s
      let name = if line.length() > 1 { line[1].s } else { "" }
      if cmd is ("if" | "ifdef" | "ifndef") {
        stack.push({
          parent: live,
          taken: false,
          emitted: false,
          otherwise: false,
        })
      }
      if cmd is ("if" | "ifdef" | "ifndef" | "elif" | "else" | "endif") {
        guard stack.last() is Some(frame) else {
          raise ParseError("Unexpected #" + cmd)
        }
        if cmd == "endif" {
          if frame.emitted {
            result.push(tok("#endif"))
          }
          ignore(stack.pop())
          live = frame.parent
          continue
        }
        if frame.otherwise {
          raise ParseError("#" + cmd + " after #else")
        }
        frame.otherwise = cmd == "else"
        if !frame.parent || frame.taken {
          live = false
          continue
        }
        let (decision, text) = match cmd {
          "else" => (Some(true), "")
          "ifdef" | "ifndef" => {
            if !ident(name) {
              raise ParseError("Expected macro identifier")
            }
            (defined(name).map(v => if cmd == "ifdef" { v } else { !v }), name)
          }
          _ => condition(line[1:].to_owned())
        }
        live = decision != Some(false)
        if decision == Some(true) {
          if frame.emitted {
            result.push(tok("#else"))
          }
          frame.taken = true
        } else if decision == None {
          let keyword = if cmd == "elif" && !frame.emitted { "if" } else { cmd }
          result.push(tok("#" + keyword + " " + text))
          frame.emitted = true
        }
        continue
      }
      if !live ||
        cmd == "line" ||
        (cmd == "extension" && name == "GL_GOOGLE_include_directive") {
        continue
      }
      if cmd == "define" || cmd == "undef" {
        if !ident(name) {
          raise ParseError("Missing macro name")
        }
        let uncertain = stack.any(f => f.emitted)
        if uncertain && !keep.contains(name) {
          keep.push(name)
        }
        if cmd == "define" {
          let mut j = 2
          let mut params = None
          if raw[1:].trim_start()[cmd.length():]
            .trim_start()
            .has_prefix(name + "(") {
            let names = []
            j += 1
            while j < line.length() && line[j].s != ")" {
              if !ident(line[j].s) {
                raise ParseError("Invalid macro parameter")
              }
              names.push(line[j].s)
              j += 1
              if j < line.length() && line[j].s == "," {
                j += 1
              }
            }
            if j >= line.length() {
              raise ParseError("Unterminated macro parameters")
            }
            params = Some(names)
            j += 1
          }
          let body = line[j:].to_owned()
          if keep.contains(name) {
            let signature = match params {
              Some(ps) => "(" + ps.join(",") + ")"
              None => ""
            }
            let text = print_code(expand_macros(body, macros, keep), flat=true)
            result.push(tok("#define " + name + signature + " " + text))
          }
          macros[name] = { params, body, }
        } else {
          if keep.contains(name) {
            result.push(tok("#undef " + name))
          }
          macros.remove(name)
        }
        if uncertain {
          unknown[name] = true
          macros.remove(name)
        } else {
          unknown.remove(name)
        }
      } else {
        result.push(tok(raw))
      }
    }
    if !stack.is_empty() {
      raise ParseError("Missing #endif")
    }
    print_code(result, flat=true)
  }
  let output = run()
  if keep.length() > options.preprocess_no_expand.length() {
    run()
  } else {
    output
  }
}
