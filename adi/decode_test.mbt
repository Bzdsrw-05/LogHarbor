///|
fn parse_failure(source : String) -> (@adi.ErrorKind, @adi.Position) raise {
  try {
    ignore(@adi.parse(source))
    fail("Expected a codec error")
  } catch {
    @adi.Problem(kind, position, _) => (kind, position)
    error => raise error
  }
}

///|
test "headerless data uses a decimal byte count and case-insensitive specifiers" {
  let doc = @adi.parse("<call:006:s>WN4AZY<name:0><eOr>")
  assert_eq(doc.header.length(), 0)
  assert_eq(doc.records.length(), 1)
  assert_eq(doc.records[0][0].name, "CALL")
  assert_eq(doc.records[0][0].type_code, Some("S"))
  assert_eq(doc.records[0][0].value, "WN4AZY")
  assert_eq(doc.records[0][1].value, "")
}

///|
test "user and application fields keep declared values and explicit type codes" {
  let doc = @adi.parse(
    "Generated <by this logger>\r\n<USERDEF1:18:E>Park Size,{S,M,XL}<eoh>\n" +
    "<Park Size:2>XL<app_forest_note:11:m>keep <EOR>!<eor>",
  )
  assert_eq(doc.header[0].value, "Park Size,{S,M,XL}")
  assert_eq(doc.header[0].line, 2)
  assert_eq(doc.records[0][0].name, "PARK SIZE")
  assert_eq(doc.records[0][1].name, "APP_FOREST_NOTE")
  assert_eq(doc.records[0][1].value, "keep <EOR>!")
  assert_eq(doc.records[0][1].line, 3)
}

///|
test "only terminators outside a value end a record or header" {
  let doc = @adi.parse(
    "prose < section\r\n<PROGRAMID:4>TEST<EOH>remarks < read <CALL:3>ABC" +
    "<NOTE:7:M>a\r\n<EOH<EOR>footnote <tail>",
  )
  assert_eq(doc.records[0][1].value, "a\r\n<EOH")
}

///|
test "all two-way splits including CRLF and embedded angle brackets decode identically" {
  let source = b"generated\r\n<ADIF_VER:5>3.1.8<EOH>\n<CALL:3>ABC<NOTES:10:M>hi\r\n<EOR>!<EOR>\r\n<CALL:3>DEF<EOR>"
  let expected = @adi.parse_bytes(source[:])
  for cut = 0; cut <= source.length(); cut = cut + 1 {
    let decoder = @adi.Decoder::new()
    let mut header = []
    let records = []
    let emit = fn(event) {
      match event {
        @adi.Header(fields) => header = fields
        @adi.Record(fields) => records.push(fields)
      }
    }
    decoder.feed(source[:cut], emit)
    decoder.feed(source[cut:], emit)
    decoder.finish()
    assert_eq(header, expected.header)
    assert_eq(records, expected.records)
  }
}

///|
test "a complete record is delivered even before the next chunk is available" {
  let decoder = @adi.Decoder::new()
  let records = []
  let emit = fn(event) {
    match event {
      @adi.Record(fields) => records.push(fields)
      @adi.Header(_) => ()
    }
  }
  decoder.feed(b"<CALL:3>ONE<EOR><CA"[:], emit)
  assert_eq(records.length(), 1)
  decoder.feed(b"LL:3>TWO<EOR>"[:], emit)
  decoder.finish()
  assert_eq(records.length(), 2)
  assert_eq(records[0][0].value, "ONE")
  assert_eq(records[1][0].value, "TWO")
}

///|
test "a parse failure carries the byte offset and does not repeat earlier events" {
  let decoder = @adi.Decoder::new()
  let mut events = 0
  let emit = fn(_event) { events += 1 }
  try {
    decoder.feed(b"<CALL:3>ABC<EOR>\r\n<CALL:-1>"[:], emit)
    fail("Expected a malformed length error")
  } catch {
    @adi.Problem(kind, position, _) => {
      assert_eq(kind, @adi.InvalidLength)
      assert_eq(position, { offset: 18L, line: 2, column: 1, })
    }
    error => raise error
  }
  assert_eq(events, 1)
  try {
    decoder.feed(b"<CALL:3>ABC<EOR>"[:], emit)
    fail("Expected failed decoder state")
  } catch {
    @adi.Problem(kind, _, _) => assert_eq(kind, @adi.InvalidState)
    error => raise error
  }
  assert_eq(events, 1)
}

///|
test "malformed documents fail at the appropriate grammar stage" {
  let vectors = [
    ("", @adi.MissingRecord),
    ("preamble\n<CALL:3>ABC<EOR>", @adi.MissingHeaderEnd),
    ("<EOH><CALL:3>ABC<EOR>", @adi.UnexpectedMarker),
    ("<CALL:3>ABC<EOR><EOR>", @adi.UnexpectedMarker),
    ("<CALL:3>ABC", @adi.MissingRecordEnd),
    ("<CALL:4>ABC", @adi.TruncatedValue),
    ("<CALL:4", @adi.TruncatedTag),
    ("<CALL:>ABC<EOR>", @adi.InvalidLength),
    ("<CALL:+3>ABC<EOR>", @adi.InvalidLength),
    ("<CALL:3:Z>ABC<EOR>", @adi.InvalidType),
    ("<CALL:3:I>ABC<EOR>", @adi.InvalidType),
    ("<CALL:3:S:N>ABC<EOR>", @adi.InvalidTag),
    ("<CALL:3\n>ABC<EOR>", @adi.InvalidTag),
    ("<CALL :3>ABC<EOR>", @adi.InvalidName),
    ("<CALL:3>ABC<CALL:1>X<EOR>", @adi.DuplicateField),
    ("<CALL:3:S>A\r\n<EOR>", @adi.InvalidValue),
    ("<NOTES:3:M>A\nB<EOR>", @adi.InvalidValue),
    ("<NOTES:2:M>A\r<EOR>", @adi.InvalidValue),
    ("<NOTES:3:M>A\rB<EOR>", @adi.InvalidValue),
    ("<NOTES:3:M>A\tB<EOR>", @adi.InvalidValue),
    ("<NAME:2>é<EOR>", @adi.NonAscii),
  ]
  for vector in vectors {
    assert_eq(parse_failure(vector.0).0, vector.1)
  }
}

///|
test "field, tag, section, record count and input budgets fail without overflowing" {
  let standard = @adi.Limits::standard()
  let cases = [
    (b"<A:2147483648>A<EOR>", standard),
    (b"<A:2>AB<EOR>", { ..standard, max_field_bytes: 1, }),
    (b"<LONG:1>A<EOR>", { ..standard, max_tag_bytes: 5, }),
    (b"<A:1>B<B:1>A<EOR>", { ..standard, max_fields_per_section: 1, }),
    (b"<A:1>B<B:1>A<EOR>", { ..standard, max_section_bytes: 11L, }),
    (b"<A:1>B<EOR><A:1>B<EOR>", { ..standard, max_records: 1, }),
    (b"<A:1>B<EOR>", { ..standard, max_input_bytes: 10L, }),
  ]
  for vector in cases {
    try {
      ignore(@adi.parse_bytes(vector.0[:], limits=vector.1))
      fail("Expected configured limit to fail")
    } catch {
      @adi.Problem(kind, _, _) => assert_eq(kind, @adi.LimitExceeded)
      error => raise error
    }
  }
  try {
    ignore(@adi.Decoder::new(limits={ ..standard, max_input_bytes: 0L, }))
    fail("Expected invalid limit")
  } catch {
    @adi.Problem(kind, _, _) => assert_eq(kind, @adi.InvalidLimit)
    error => raise error
  }
}

///|
test "historical international definitions are dormant in ADI headers" {
  let header = "ADIF export\r\n<USERDEF8:6:I>NICK_I<USERDEF9:6:G>NOTE_G<EOH>\r\n"
  let document = @adi.parse(header + "<CALL:3>ABC<EOR>")
  assert_eq(document.header[0].type_code, Some("I"))
  assert_eq(document.header[1].type_code, Some("G"))
  let converted = @adi.parse(@adi.write(document))
  assert_eq(converted.header[0].value, "NICK_I")
  assert_eq(converted.header[1].value, "NOTE_G")
  assert_eq(parse_failure(header + "<nick_i:3>ABC<EOR>").0, @adi.InvalidType)
  assert_eq(parse_failure(header + "<NOTE_G:3:M>ABC<EOR>").0, @adi.InvalidType)
  let forbidden = {
    ..document,
    records: [[{ name: "nick_i", type_code: None, value: "ABC", line: 8, }]],
  }
  try {
    ignore(@adi.write(forbidden))
    fail("Expected a dormant definition to be rejected in record data")
  } catch {
    @adi.Problem(kind, position, _) => {
      assert_eq(kind, @adi.InvalidType)
      assert_eq(position.line, 8)
    }
    error => raise error
  }
}

///|
test "standard international fields require ADX even without a type indicator" {
  let (kind, position) = parse_failure("<name_intl:3>ABC<EOR>")
  assert_eq(kind, @adi.InvalidType)
  assert_eq(position.offset, 0L)
  let custom = @adi.parse(
    "ADIF export\r\n<USERDEF1:9:S>CUST_INTL<EOH><CUST_INTL:3>ABC<EOR>",
  )
  assert_eq(custom.records[0][0].name, "CUST_INTL")
  assert_eq(@adi.parse(@adi.write(custom)).records[0][0].value, "ABC")
}
