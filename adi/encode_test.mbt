///|
test "headerless writes begin at a data tag and compute lengths from values" {
  let text = @adi.write({
    header: [],
    records: [
      [
        { name: "call", type_code: Some("s"), value: "ABC", line: 0, },
        { name: "app_test_angle", type_code: None, value: "a<EOR>b", line: 0, },
      ],
    ],
  })
  assert_eq(text, "<CALL:3:S>ABC\r\n<APP_TEST_ANGLE:7>a<EOR>b\r\n<EOR>\r\n")
  let doc = @adi.parse(text)
  assert_eq(doc.records[0][1].value, "a<EOR>b")
}

///|
test "header and per-record writing preserve user definitions and multiline values" {
  let text = @adi.write_header([
      {
        name: "USERDEF1",
        type_code: Some("n"),
        value: "Power,{0:10}",
        line: 0,
      },
    ]) +
    @adi.write_record([
      { name: "POWER", type_code: Some("N"), value: "7.5", line: 0, },
      { name: "COMMENT", type_code: Some("M"), value: "A\r\nB", line: 0, },
      { name: "NAME", type_code: None, value: "", line: 0, },
    ])
  assert_eq(
    text,
    "ADIF export\r\n<USERDEF1:12:N>Power,{0:10}\r\n<EOH>\r\n" +
    "<POWER:3:N>7.5\r\n<COMMENT:4:M>A\r\nB\r\n<NAME:0>\r\n<EOR>\r\n",
  )
  let parsed = @adi.parse(text)
  assert_eq(parsed.header[0].value, "Power,{0:10}")
  assert_eq(parsed.records[0][1].value, "A\r\nB")
  assert_eq(parsed.records[0][2].value, "")
}

///|
test "unrepresentable model content fails instead of being dropped or transliterated" {
  let cases : Array[(Array[@model.Field], @adi.ErrorKind)] = [
    (
      [{ name: "CALL", type_code: None, value: "你好", line: 6, }],
      @adi.InvalidValue,
    ),
    (
      [{ name: "NAME_INTL", type_code: None, value: "ABC", line: 6, }],
      @adi.InvalidType,
    ),
    (
      [{ name: "NAME:", type_code: None, value: "ABC", line: 6, }],
      @adi.InvalidName,
    ),
    (
      [{ name: "NOTES", type_code: Some("M"), value: "bad\nnewline", line: 6, }],
      @adi.InvalidValue,
    ),
    (
      [
        { name: "CALL", type_code: None, value: "A", line: 6, },
        { name: "call", type_code: None, value: "B", line: 6, },
      ],
      @adi.DuplicateField,
    ),
  ]
  for vector in cases {
    try {
      ignore(@adi.write_record(vector.0))
      fail("Expected invalid record to be rejected")
    } catch {
      @adi.Problem(kind, position, _) => {
        assert_eq(kind, vector.1)
        assert_eq(position.line, 6)
      }
      error => raise error
    }
  }
}
