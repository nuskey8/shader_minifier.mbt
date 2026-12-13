///|
/// HLSL permits a trailing initializer comma and optional semicolons on methods.
fn normalize_hlsl(a : Array[Token], in_struct~ : Bool = false) -> Unit {
  let mut i = 0
  while i < a.length() {
    let t = a[i]
    if t.s == "{" {
      let is_struct = (i >= 1 && a[i - 1].s == "struct") ||
        (i >= 2 && a[i - 2].s == "struct")
      if t.items.last() is Some(v) && v.s == "," {
        ignore(t.items.pop())
      }
      normalize_hlsl(t.items, in_struct=is_struct)
      if in_struct &&
        i > 0 &&
        a[i - 1].s == "(" &&
        (i + 1 == a.length() || a[i + 1].s != ";") {
        a.insert(i + 1, tok(";"))
      }
    }
    i += 1
  }
}

///|
fn hlsl_type(s : String) -> Bool {
  match s {
    "half"
    | "float2"
    | "float3"
    | "float4"
    | "int2"
    | "int3"
    | "int4"
    | "uint2"
    | "uint3"
    | "uint4"
    | "bool2"
    | "bool3"
    | "bool4"
    | "half2"
    | "half3"
    | "half4"
    | "float2x2"
    | "float3x3"
    | "float4x4"
    | "matrix" => true
    _ => false
  }
}

///|
/// Recognize resource declarations with nested template arguments, including >>.
fn resource_name(a : Array[Token], i : Int32) -> Int32? {
  if i + 1 >= a.length() ||
    a[i + 1].s != "<" ||
    !(a[i].s.has_suffix("Buffer") ||
    a[i].s.has_prefix("Texture") ||
    a[i].s.has_prefix("RWTexture")) {
    return None
  }
  let mut depth = 0
  for j = i + 1; j < a.length(); j = j + 1 {
    match a[j].s {
      "<" => depth += 1
      ">" => depth -= 1
      ">>" => depth -= 2
      ";" | "{" => return None
      _ => ()
    }
    if depth == 0 && j + 1 < a.length() && ident(a[j + 1].s) {
      return Some(j + 1)
    }
  }
  None
}
