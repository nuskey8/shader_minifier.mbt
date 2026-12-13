// Adapted from Shader Minifier (Apache-2.0). See THIRD_PARTY_NOTICES.txt.

///|
#derive(FromJson, Eq)
pub(all) enum FieldNames {
  XYZW
  RGBA
  STPQ
}

///|
#derive(FromJson)
pub(all) struct Options {
  hlsl : Bool
  field_names : FieldNames
  preserve_externals : Bool
  preserve_all_globals : Bool
  no_renaming : Bool
  no_renaming_list : Array[String]
  aggressive_inlining : Bool
  move_declarations : Bool
  no_inlining : Bool
  no_remove_unused : Bool
  no_overloading : Bool
  no_sequence : Bool
  preprocess : Bool
  defines : Array[String]
  preprocess_no_expand : Array[String]
}

///|
pub impl Default for Options with fn default() {
  {
    hlsl: false,
    field_names: XYZW,
    preserve_externals: false,
    preserve_all_globals: false,
    no_renaming: false,
    no_renaming_list: [],
    aggressive_inlining: false,
    move_declarations: false,
    no_inlining: false,
    no_remove_unused: false,
    no_overloading: false,
    no_sequence: false,
    preprocess: false,
    defines: [],
    preprocess_no_expand: [],
  }
}

///|
pub suberror ParseError {
  ParseError(String)
}

///|
priv struct Token {
  separate : Bool
  mut s : String
  items : Array[Token]
}

///|
fn tok(s : String) -> Token {
  { s, items: [], separate: false, }
}

///|
fn word(c : Char) -> Bool {
  c == '_' || c.is_ascii_alphabetic() || !c.is_ascii()
}

///|
fn ident(s : String) -> Bool {
  s.length() > 0 && word(s.get_char(0).unwrap())
}

///|
fn number(s : String) -> Bool {
  s.length() > 0 &&
  (
    s[0] is ('0'..<='9') ||
    (s[0] == '.' && s.length() > 1 && s[1] is ('0'..<='9'))
  )
}

///|
fn close(s : String) -> String {
  match s {
    "(" => ")"
    "[" => "]"
    "{" => "}"
    _ => ""
  }
}

///|
fn pair(s : String) -> Bool {
  match s {
    "++"
    | "--"
    | "&&"
    | "||"
    | "^^"
    | "<<"
    | ">>"
    | "+="
    | "-="
    | "*="
    | "/="
    | "%="
    | "&="
    | "|="
    | "^="
    | "=="
    | "!="
    | "<="
    | ">=" => true
    _ => false
  }
}

///|
fn lex(src : String, flat~ : Bool = false) -> Array[Token] raise ParseError {
  let a = src.to_array()
  let n = a.length()
  fn at(i : Int32) -> Char {
    if i < n {
      a[i]
    } else {
      '\u0000'
    }
  }
  fn after_comment(start : Int32) -> Int32 raise ParseError {
    for i = start + 2; i < n; i = i + 1 {
      if at(i) == '*' && at(i + 1) == '/' {
        return i + 2
      }
    }
    raise ParseError("Unterminated block comment")
  }
  let root = tok("")
  let stack = [root]
  let mut i = 0
  while i < n {
    let start = i
    let c = a[i]
    i += 1
    if c.is_ascii_whitespace() || c == '\uFEFF' {
      continue
    }
    if c == '/' && at(i) == '/' {
      if at(i + 1) == '[' {
        i += 2
        while i < n && at(i).is_ascii_whitespace() {
          i += 1
        }
        let begin = i
        while i < n && !(at(i) == '/' && at(i + 1) == '/' && at(i + 2) == ']') {
          i += 1
        }
        if i == n {
          raise ParseError("Unterminated verbatim region")
        }
        stack.last().unwrap().items.push(
          tok("//[" + String::from_array(a[begin:i])),
        )
        i += 3
      } else {
        while i < n && at(i) != '\n' && at(i) != '\r' {
          i += 1
        }
      }
      continue
    }
    if c == '/' && at(i) == '*' {
      i = after_comment(start)
      continue
    }
    if c == '#' {
      let line = StringBuilder()
      line.write_char('#')
      let mut quote = '\u0000'
      while i < n {
        let ch = at(i)
        if ch == '\\' && at(i + 1) is ('\n' | '\r') {
          i += 2
          if at(i - 1) == '\r' && at(i) == '\n' {
            i += 1
          }
          continue
        }
        if ch is ('\n' | '\r') {
          break
        }
        if quote != '\u0000' {
          if ch == quote {
            quote = '\u0000'
          } else if ch == '\\' && i + 1 < n {
            line.write_char(ch)
            i += 1
          }
        } else if ch == '/' && at(i + 1) == '*' {
          i = after_comment(i)
          continue
        } else if ch == '/' && at(i + 1) == '/' {
          break
        } else if ch is ('"' | '\'') {
          quote = ch
        }
        line.write_char(at(i))
        i += 1
      }
      stack.last().unwrap().items.push(tok(line.to_string()))
      continue
    } else if word(c) {
      while word(at(i)) || at(i).is_ascii_digit() {
        i += 1
      }
    } else if c.is_ascii_digit() || (c == '.' && at(i).is_ascii_digit()) {
      if c == '0' && at(i) is ('x' | 'X') {
        i += 1
        while at(i).is_ascii_hexdigit() {
          i += 1
        }
      } else {
        while at(i).is_ascii_digit() {
          i += 1
        }
        if c != '.' && at(i) == '.' {
          i += 1
          while at(i).is_ascii_digit() {
            i += 1
          }
        }
        if at(i) is ('e' | 'E') {
          i += 1
          if at(i) is ('+' | '-') {
            i += 1
          }
          if !at(i).is_ascii_digit() {
            raise ParseError("Missing exponent at \{i}")
          }
          while at(i).is_ascii_digit() {
            i += 1
          }
        }
      }
      while at(i) is ('u' | 'U' | 'f' | 'F' | 'l' | 'L') {
        i += 1
      }
    } else if c == '"' || c == '\'' {
      while i < n && at(i) != c {
        if at(i) == '\\' {
          i += 1
        }
        i += 1
      }
      if i >= n {
        raise ParseError("Unterminated string")
      }
      i += 1
    } else if i < n && pair(String::from_array(a[start:i + 1])) {
      i += 1
      if c is ('<' | '>') && at(i - 1) == c && at(i) == '=' {
        i += 1
      }
    }
    let s = String::from_array(a[start:i])
    if flat {
      root.items.push(tok(s))
      continue
    }
    if s == ")" || s == "}" || s == "]" {
      if close(stack.last().unwrap().s) != s {
        raise ParseError("Unexpected \{s} at \{start}")
      }
      ignore(stack.pop())
    } else {
      let t = tok(if number(s) { decimal(s) } else { s })
      stack.last().unwrap().items.push(t)
      if close(s) != "" {
        if stack.length() > 256 {
          raise ParseError("Nesting limit exceeded")
        }
        stack.push(t)
      }
    }
  }
  if stack.length() != 1 {
    raise ParseError("Missing " + close(stack.last().unwrap().s))
  }
  root.items
}

///|
/// Compare fixed point with a decimal mantissa shifted entirely into the exponent.
fn decimal(s : String, output~ : Bool = false) -> String {
  if s.length() > 1 && s[0] == '0' {
    let hex = s[1] is ('x' | 'X')
    let start = if hex { 2 } else { 0 }
    let mut last = s.length()
    while last > start && s[last - 1] is ('U' | 'u' | 'l' | 'L') {
      last -= 1
    }
    if hex || !s.contains_any(chars=".Ee") {
      let n = @string.parse_int64(s[start:last], radix=if hex { 16 } else { 8 }) catch {
        _ => return s
      }
      return n.to_string() + s[last:].to_owned()
    }
  }
  let mut end = s.length()
  while end > 0 && s[end - 1] is ('f' | 'F' | 'l' | 'L') {
    end -= 1
  }
  let suffix = s[end:].to_owned()
  let mut exp = 0
  let mut point = -1
  let digits = StringBuilder()
  for i = 0; i < end; i = i + 1 {
    match s[i] {
      'e' | 'E' => {
        exp = @string.parse_int(s[i + 1:end]) catch { _ => return s }
        if exp < -1000 || exp > 1000 {
          return s
        }
        if point < 0 {
          point = i
        }
        break
      }
      '.' => point = i
      '0'..<='9' => digits.write_char(s.get_char(i).unwrap())
      _ => return s
    }
  }
  if point < 0 {
    return s
  }
  let d = digits.to_string()
  let mut left = 0
  let mut right = d.length()
  while left < right && d[left] == '0' {
    left += 1
  }
  if left == right {
    return "0." + suffix
  }
  while d[right - 1] == '0' {
    right -= 1
  }
  let m = d[left:right].to_owned()
  let p = point + exp - left
  let sci = m + "e" + (p - m.length()).to_string()
  // Upstream rounds the fixed-point candidate in the printer, after folding.
  if output && (p < -16 || (p == -16 && m[0] < '5')) {
    return "0." + suffix
  }
  if p > 64 {
    return sci + suffix
  }
  let fixed = if p <= 0 {
    "." + "0".repeat(-p) + m
  } else if p >= m.length() {
    m + "0".repeat(p - m.length()) + "."
  } else {
    m[:p].to_owned() + "." + m[p:].to_owned()
  }
  (if fixed.length() <= sci.length() { fixed } else { sci }) + suffix
}

///|
fn print_code(
  ts : Array[Token],
  flat~ : Bool = false,
  output~ : Bool = false,
) -> String {
  let out = StringBuilder()
  let mut prev = ""
  fn emit(s : String, separate : Bool) {
    if s.has_prefix("#") {
      if prev != "" {
        out.write_char('\n')
      }
      out.write_string(s)
      out.write_char('\n')
      prev = ""
    } else {
      let word_start = if (prev == "return" || prev == "else" || prev == "do") &&
        s.length() == 1 &&
        placeholder(s[0].to_int()) {
        placeholder_word(s[0].to_int())
      } else {
        ident(s)
      }
      if separate ||
        (
          (ident(prev) || number(prev)) &&
          (word_start || (number(s) && !s.has_prefix(".")))
        ) ||
        (number(prev) && s == ".") ||
        (prev == "." && number(s)) ||
        (prev == "+" && s.has_prefix("+")) ||
        (prev == "-" && s.has_prefix("-")) ||
        (prev == "/" && (s == "/" || s == "*")) ||
        (prev.length() == 1 && s.length() == 1 && pair(prev + s)) {
        out.write_char(' ')
      }
      out.write_string(s)
      prev = s
    }
  }
  fn walk(tokens : Array[Token], nested : Bool) -> Unit {
    for t in tokens {
      if nested && t.s.has_prefix("#") && prev == "" {
        out.write_char('\n')
      }
      if t.s.has_prefix("//[") {
        out.write_string(t.s[3:].to_owned())
        prev = ""
      } else {
        emit(
          if output && number(t.s) {
            decimal(t.s, output=true)
          } else {
            t.s
          },
          t.separate,
        )
      }
      if !flat && close(t.s) != "" {
        walk(t.items, true)
        emit(close(t.s), false)
      }
    }
  }
  walk(ts, false)
  out.to_string()
}

///|
#derive(ToJson)
pub struct Output {
  code : String
  externals : Map[String, String]
}

///|
/// Minify one GLSL or HLSL source. Set `options.hlsl` for HLSL.
///
/// ```mbt check
/// test {
///   let source = "void main() { gl_FragColor = vec4(1.0, 1.0, 1.0, 1.0); }"
///   assert_eq(
///     @shader_minifier.minify(source),
///     "void main(){gl_FragColor=vec4(1);}",
///   )
/// }
/// ```
pub fn minify(
  source : String,
  options~ : Options = Default::default(),
) -> String raise ParseError {
  minify_with_map(source, options~).code
}

///|
/// Return the shader and a mapping from original external names to emitted names.
pub fn minify_with_map(
  source : String,
  options~ : Options = Default::default(),
) -> Output raise ParseError {
  let result = minify_many([source], options~)
  { code: result.code[0], externals: result.externals, }
}

///|
#derive(ToJson)
pub struct BatchOutput {
  code : Array[String]
  externals : Map[String, String]
}

///|
/// Optimize each source independently, then share names across shader stages.
pub fn minify_many(
  sources : Array[String],
  options~ : Options = Default::default(),
) -> BatchOutput raise ParseError {
  let files = []
  let program = []
  let scopes = Map([])
  for index, source in sources {
    let ts = lex(
      if options.preprocess {
        preprocess(source, options)
      } else {
        source
      },
    )
    if options.hlsl {
      normalize_hlsl(ts)
    }
    ts.retain(t => !t.s.has_prefix("#line "))
    let code = parse_program(ts)
    optimize(code, options)
    if !options.no_renaming {
      for key, scope in disambiguate(code, options, index) {
        scopes[key] = scope
      }
    }
    let emitted = program_tokens(code)
    walk(emitted, clean_directive)
    program.append(code)
    files.push(emitted)
  }
  let externals = if options.no_renaming {
    Map([])
  } else {
    rename(program, files, options, scopes)
  }
  { code: files.map(file => print_code(file, output=true)), externals, }
}
