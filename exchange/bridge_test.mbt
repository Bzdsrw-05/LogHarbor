///|
test "preserves program and multiword field identity when header establishes ownership" {
  let source = "ADIF\n<PROGRAMID:3>FOO<EOH><CALL:4>W1AW<APP_FOO_RX_NOTE:5:S>hello<EOR>"
  let converted = @exchange.adi_to_adx(source)
  let parsed = @adx.parse_file(converted)
  assert_eq(parsed.application_names[0].program, "FOO")
  assert_eq(parsed.application_names[0].name, "RX_NOTE")
  let (again, changes) = @exchange.adx_to_adi(converted)
  assert_eq(changes.length(), 0)
  let original_record = @adi.parse(source).records[0]
  assert_true(
    @model.record_equal(@adi.parse(again).records[0], original_record),
  )
}

///|
test "portable projection needs ASCII and reports each conversion" {
  let source =
    #|<ADX><HEADER/><RECORDS><RECORD><CALL>W1AW</CALL><NAME_INTL>Vera</NAME_INTL><NOTES_INTL>one&#xA;two</NOTES_INTL></RECORD></RECORDS></ADX>
  let (text, changes) = @exchange.adx_to_adi(source, policy=PortableAscii)
  assert_eq(changes.length(), 3)
  let record = @adi.parse(text).records[0]
  assert_eq(@model.field_value(record, "NAME"), Some("Vera"))
  assert_eq(@model.field_value(record, "NOTES"), Some("one\r\ntwo"))
  try {
    ignore(@exchange.adx_to_adi(source))
    fail("exact mode accepted ADX-only field")
  } catch {
    @exchange.CannotProject(_, _, name, _) => assert_eq(name, "NAME_INTL")
    error => raise error
  }
}

///|
test "a different ASCII companion requires an explicit policy" {
  let source =
    #|<ADX><HEADER/><RECORDS><RECORD><CALL>W1AW</CALL><NAME>Vera</NAME><NAME_INTL>维拉</NAME_INTL></RECORD></RECORDS></ADX>
  try {
    ignore(@exchange.adx_to_adi(source, policy=PortableAscii))
    fail("lossless mode accepted replacement")
  } catch {
    @exchange.CannotProject(_, _, name, _) => assert_eq(name, "NAME_INTL")
    error => raise error
  }
  let (text, changes) = @exchange.adx_to_adi(source, policy=UseAsciiCompanions)
  assert_eq(changes.length(), 1)
  assert_eq(changes[0].kind, @exchange.UsedAsciiCompanion)
  assert_eq(
    @model.field_value(@adi.parse(text).records[0], "NAME"),
    Some("Vera"),
  )
}

///|
test "flattened application identity collision is rejected" {
  let source =
    #|<ADX><HEADER/><RECORDS><RECORD><APP PROGRAMID="A_B" FIELDNAME="C" TYPE="N">1</APP></RECORD><RECORD><APP PROGRAMID="A" FIELDNAME="B_C" TYPE="N">2</APP></RECORD></RECORDS></ADX>
  try {
    ignore(@exchange.adx_to_adi(source))
    fail("application identity collision escaped")
  } catch {
    @exchange.CannotProject(_, _, _, message) =>
      assert_true(message.contains("collide"))
    error => raise error
  }
}

///|
test "explicit approval is required to flatten ambiguous ADX application identities" {
  let source =
    #|<ADX><HEADER/><RECORDS><RECORD><CALL>W1AW</CALL><APP PROGRAMID="FIELD_STATION" FIELDNAME="RIG_NOTE" TYPE="S">test</APP></RECORD></RECORDS></ADX>
  try {
    ignore(@exchange.adx_to_adi(source))
    fail("ADI lost separate application identities")
  } catch {
    @exchange.CannotProject(_, _, _, message) =>
      assert_true(message.contains("separate APP names"))
    error => raise error
  }
  let (adi, changes) = @exchange.adx_to_adi(source, allow_flat_app=true)
  assert_eq(changes[0].kind, @exchange.FlattenedApplicationIdentity)
  let adx = @exchange.adi_to_adx(adi, programs=["FIELD_STATION"])
  let parsed = @adx.parse_file(adx)
  assert_eq(parsed.application_names[0].program, "FIELD_STATION")
  assert_eq(parsed.application_names[0].name, "RIG_NOTE")
}

///|
test "ADX application attributes that are forbidden inside ADI tags fail early" {
  let source =
    #|<ADX><HEADER/><RECORDS><RECORD><CALL>W1AW</CALL><APP PROGRAMID="CO: TOOL" FIELDNAME="NOTE" TYPE="S">value</APP></RECORD></RECORDS></ADX>
  try {
    ignore(@exchange.adx_to_adi(source, allow_flat_app=true))
    fail("unrepresentable ADI tag succeeded")
  } catch {
    @exchange.CannotProject(_, _, _, message) =>
      assert_true(message.contains("forbidden"))
    error => raise error
  }
}
