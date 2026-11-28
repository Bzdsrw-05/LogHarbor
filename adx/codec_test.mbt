///|
test "international text, XML references and user constraints round trip" {
  let header =
    #|<HEADER><ADIF_VER>3.1.8</ADIF_VER><USERDEF FIELDID="1" TYPE="E" ENUM="{A,B}">Size</USERDEF></HEADER>
  let record =
    #|<RECORD><CALL>W1AW</CALL><COMMENT_INTL>电台 &#x1F4FB; &amp; &lt;实测&gt;</COMMENT_INTL><USERDEF FIELDNAME="size">B</USERDEF></RECORD>
  let source = "<ADX>" + header + "<RECORDS>" + record + "</RECORDS></ADX>"
  let file = @adx.parse_file(source)
  assert_eq(file.document.header[1].value, "SIZE,{A,B}")
  assert_eq(file.document.records[0][1].value, "电台 📻 & <实测>")
  let decoded = @adx.parse(@adx.write_file(file))
  assert_true(@model.record_equal(decoded.header, file.document.header))
  assert_true(@model.record_equal(decoded.records[0], file.document.records[0]))
}

///|
test "ADX preserves the two application names when ADI spelling is ambiguous" {
  let input =
    #|<ADX><HEADER/><RECORDS><RECORD><APP PROGRAMID="SL_A" FIELDNAME="MY_KEY" TYPE="m">one&#xD;&#xA;two</APP></RECORD></RECORDS></ADX>
  let result = @adx.parse_file(input)
  assert_eq(result.application_names[0].program, "SL_A")
  assert_eq(result.document.records[0][0].name, "APP_SL_A_MY_KEY")
  assert_eq(result.document.records[0][0].value, "one\r\ntwo")
  let decoded = @adx.parse_file(@adx.write_file(result))
  assert_eq(decoded.application_names, result.application_names)
  assert_eq(decoded.document.records[0][0].value, "one\r\ntwo")
  try {
    ignore(@adx.write(result.document))
    fail("expected explicit split")
  } catch {
    @adx.InvalidAdx(_, _, message) => assert_true(message.contains("ambiguous"))
    error => raise error
  }
}

///|
test "namespace prefixes, processing instructions and comments are ignored" {
  let source =
    #|<?convert stage="verify"?> <radio:ADX xmlns:radio="urn:sample"><!-- <!DOCTYPE placeholder> --><radio:HEADER/><radio:RECORDS><radio:RECORD><radio:CALL>AB1C<?sample flag?></radio:CALL></radio:RECORD></radio:RECORDS></radio:ADX>
  let document = @adx.parse(source)
  assert_eq(document.records[0][0].value, "AB1C")
}

///|
test "reject invalid ADX constructs and resource bound violations" {
  let invalid = [
    "<!DOCTYPE ADX><ADX><HEADER/><RECORDS/></ADX>", "<ADX><HEADER/><RECORDS><RECORD><CALL>&other;</CALL></RECORD></RECORDS></ADX>",
    "<ADX><HEADER/><RECORDS><RECORD><CALL><![CDATA[A]]></CALL></RECORD></RECORDS></ADX>",
    "<ADX><RECORDS/><HEADER/></ADX>", "<ADX><HEADER/><RECORDS><RECORD><CALL><B>A</B></CALL></RECORD></RECORDS></ADX>",
    "<ADX><HEADER/><RECORDS><RECORD><CALL flag=\"1\">A</CALL></RECORD></RECORDS></ADX>",
  ]
  for entry in invalid {
    try {
      ignore(@adx.parse(entry))
      fail("expected invalid ADX")
    } catch {
      @adx.InvalidAdx(_, _, _) => ()
      error => raise error
    }
  }
  let limits = { ..@adx.default_limits(), max_records: 0, }
  try {
    ignore(
      @adx.parse("<ADX><HEADER/><RECORDS><RECORD/></RECORDS></ADX>", limits~),
    )
    fail("expected resource limit")
  } catch {
    @adx.InvalidAdx(_, _, message) =>
      assert_true(message.contains("record limit"))
    error => raise error
  }
}

///|
test "optional APP type is absent in the model and in an ADX round trip" {
  let input =
    #|<ADX><HEADER/><RECORDS><RECORD><APP PROGRAMID="LOGGER" FIELDNAME=" NOTE">payload</APP></RECORD></RECORDS></ADX>
  let decoded = @adx.parse_file(input)
  assert_eq(decoded.document.records[0][0].type_code, None)
  assert_eq(decoded.application_names[0].name, " NOTE")
  let exported = @adx.write_file(decoded)
  assert_false(exported.contains("TYPE="))
}

///|
test "enumeration values can contain colons and outer whitespace CDATA is harmless" {
  let source =
    #|<ADX><HEADER><USERDEF FIELDID="1" TYPE="E" ENUM="{A:B,C}">TRAIN_TYPE</USERDEF></HEADER><RECORDS><![CDATA[ ]]><RECORD><CALL>W1AW</CALL><USERDEF FIELDNAME="TRAIN_TYPE">A:B</USERDEF></RECORD></RECORDS></ADX>
  let parsed = @adx.parse_file(source)
  let normalized = @adx.write_file(parsed)
  assert_true(normalized.contains("ENUM=\"{A:B,C}\""))
  assert_eq(@adx.parse(normalized).records[0][1].value, "A:B")
}

///|
test "ADX retains APP attributes containing ADI punctuation" {
  let source =
    #|<ADX><HEADER/><RECORDS><RECORD><APP PROGRAMID="CO: TOOL" FIELDNAME="NOTE, (A)&amp;B" TYPE="S">value</APP></RECORD></RECORDS></ADX>
  let parsed = @adx.parse_file(source)
  assert_eq(parsed.application_names[0].program, "CO: TOOL")
  assert_eq(parsed.application_names[0].name, "NOTE, (A)&B")
  let output = @adx.write_file(parsed)
  assert_true(output.contains("FIELDNAME=\"NOTE, (A)&amp;B\""))
  let reparsed = @adx.parse_file(output)
  assert_eq(reparsed.application_names, parsed.application_names)
  assert_true(
    @model.record_equal(
      reparsed.document.records[0],
      parsed.document.records[0],
    ),
  )
}

///|
test "PositiveInteger has no ADX extension type indicator" {
  let source =
    #|<ADX><HEADER/><RECORDS><RECORD><APP PROGRAMID="TOOL" FIELDNAME="NOTE" TYPE="P">12</APP></RECORD></RECORDS></ADX>
  try {
    ignore(@adx.parse_file(source))
    fail("expected unsupported type indicator to fail")
  } catch {
    @adx.InvalidAdx(_, _, message) =>
      assert_true(message.contains("invalid APP TYPE"))
    error => raise error
  }
}

///|
test "schema-instance nil means absent and preserves neighboring APP offsets" {
  let source =
    #|<ADX xmlns:meta="http://www.w3.org/2001/XMLSchema-instance"><HEADER/><RECORDS><RECORD><TEN_TEN meta:nil="true"/><COMMENT meta:nil="1"/><CALL meta:nil="false">W1AW</CALL><APP PROGRAMID="P" FIELDNAME="NOTE" TYPE="N">7</APP></RECORD></RECORDS></ADX>
  let file = @adx.parse_file(source)
  assert_eq(file.document.records[0].length(), 2)
  assert_eq(file.document.records[0][0].name, "CALL")
  assert_eq(file.application_names[0].field, 1)
  let encoded = @adx.write_file(file)
  assert_false(encoded.contains("TEN_TEN"))
  assert_eq(@adx.parse(encoded).records[0][1].value, "7")
}

///|
test "namespace-resolved nil rejects content, bad booleans and disallowed elements" {
  let prefix =
    #|<ADX xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><HEADER/><RECORDS><RECORD>
  let suffix = "</RECORD></RECORDS></ADX>"
  let invalid = [
    prefix + "<SILENT_KEY xsi:nil=\"true\">Y</SILENT_KEY>" + suffix,
    prefix + "<COMMENT xsi:nil=\"true\"> </COMMENT>" + suffix,
    prefix + "<COMMENT xsi:nil=\"maybe\"/>" + suffix,
    prefix + "<TIME_ON xsi:nil=\"true\"/>" + suffix,
    prefix + "<COMMENT nil=\"true\"/>" + suffix,
    "<ADX xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\"><HEADER xsi:nil=\"false\"/><RECORDS/></ADX>",
  ]
  for example in invalid {
    try {
      ignore(@adx.parse(example))
      fail("expected invalid schema-instance nil")
    } catch {
      @adx.InvalidAdx(_, _, _) => ()
      error => raise error
    }
  }
}

///|
test "nil still counts against the source field limit" {
  let source =
    #|<ADX xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><HEADER/><RECORDS><RECORD><COMMENT xsi:nil="true"/><CALL>W1AW</CALL></RECORD></RECORDS></ADX>
  let limits = { ..@adx.default_limits(), max_fields: 1, }
  try {
    ignore(@adx.parse(source, limits~))
    fail("expected source field count limit")
  } catch {
    @adx.InvalidAdx(_, _, message) =>
      assert_true(message.contains("field count limit"))
    error => raise error
  }
}
