///|
fn parse_log(definitions : String, contact : String) -> @adx.AdxFile raise {
  @adx.parse_file(
    "<ADX><HEADER>" +
    definitions +
    "</HEADER><RECORDS><RECORD>" +
    "<QSO_DATE>20261128</QSO_DATE><TIME_ON>120000</TIME_ON><BAND>20M</BAND>" +
    "<MODE>SSB</MODE><STATION_CALLSIGN>W1ABC</STATION_CALLSIGN>" +
    contact +
    "</RECORD></RECORDS></ADX>",
  )
}

///|
test "ledger renumbers colliding source IDs and retains both custom definitions" {
  let left = parse_log(
    (
      #|<PROGRAMID>FIELD</PROGRAMID><USERDEF FIELDID="1" TYPE="N">POWER_STEP</USERDEF>
    ),
    (
      #|<CALL>W1AW</CALL><USERDEF FIELDNAME="POWER_STEP">7</USERDEF>
    ),
  )
  let right = parse_log(
    (
      #|<USERDEF FIELDID="1" TYPE="E" ENUM="{A,B}">CABINET</USERDEF>
    ),
    (
      #|<CALL>W9ZZ</CALL><USERDEF FIELDNAME="CABINET">A</USERDEF>
    ),
  )
  let merged = @ledger.merge_files(left, right)
  let parsed = @adx.parse(@adx.write_file(merged.file))
  assert_eq(parsed.records.length(), 2)
  assert_eq(@model.field_value(parsed.header, "USERDEF1"), Some("POWER_STEP"))
  assert_eq(
    @model.field_value(parsed.header, "USERDEF2"),
    Some("CABINET,{A,B}"),
  )
  assert_eq(merged.header_changes.length(), 2)
}

///|
test "ledger preserves application attributes when record indices move" {
  let left = parse_log("", "<CALL>W1AW</CALL>")
  let right = parse_log(
    "",
    (
      #|<CALL>W9ZZ</CALL><APP PROGRAMID="MY_APP" FIELDNAME="BAND_ALIAS" TYPE="S">HF</APP>
    ),
  )
  let merged = @ledger.merge_files(left, right)
  let result = @adx.parse_file(@adx.write_file(merged.file))
  assert_eq(result.application_names[0].program, "MY_APP")
  assert_eq(result.application_names[0].name, "BAND_ALIAS")
  assert_eq(result.application_names[0].record, 1)
}

///|
test "different meanings of the same user field fail before output" {
  let left = parse_log(
    (
      #|<USERDEF FIELDID="1" TYPE="N">POWER_STEP</USERDEF>
    ),
    "<CALL>W1AW</CALL>",
  )
  let right = parse_log(
    (
      #|<USERDEF FIELDID="5" TYPE="S">POWER_STEP</USERDEF>
    ),
    "<CALL>W9ZZ</CALL>",
  )
  try {
    ignore(@ledger.merge_files(left, right))
    fail("conflicting definitions should fail")
  } catch {
    @ledger.ConflictingDefinition(name, _, _) => assert_eq(name, "POWER_STEP")
    error => raise error
  }
}
