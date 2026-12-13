///|
fn read(i : Int32) -> Int32 = "shader" "read"

///|
fn write(b : Int32) -> Unit = "shader" "write"

///|
#export_name("minify")
pub fn minify(length : Int32) -> Int32 {
  let input = Bytes::makei(length, i => read(i).to_byte())
  let result : Json = try {
    let (sources, options) : (Array[String], @lib.Options) = @json.from_json(
      @json.parse(@utf8.decode(input)),
    )
    ToJson::to_json(@lib.minify_many(sources, options~))
  } catch {
    @lib.ParseError(msg) => Json::string(msg)
    _ => Json::string("Invalid shader minifier options")
  }
  let bytes = @utf8.encode(result.stringify())
  for b in bytes {
    write(b.to_int())
  }
  bytes.length()
}
