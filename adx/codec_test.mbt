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
