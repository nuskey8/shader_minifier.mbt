///|
test "upstream decimal formatting" {
  for
    (src, expected) in [
      ("0.00000012345", "12345e-11"),
      ("1.20e+4", "12e3"),
      ("0.004", ".004"),
      ("123456700000000.", "1234567e8"),
      ("1.234567891234", "1.234567891234"),
      ("0.0f", "0.f"),
      ("0xFFu", "255u"),
    ] {
    assert_eq(decimal(src), expected)
  }
}
