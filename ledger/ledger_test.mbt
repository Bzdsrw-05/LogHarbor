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

///|
test "colliding flat application names require review and keep both qualified records" {
  let left = parse_log(
    "",
    (
      #|<CALL>W1AW</CALL><APP PROGRAMID="FIELD_LOG" FIELDNAME="NOTE" TYPE="S">value</APP>
    ),
  )
  let right = parse_log(
    "",
    (
      #|<CALL>W1AW</CALL><APP PROGRAMID="FIELD" FIELDNAME="LOG_NOTE" TYPE="S">value</APP>
    ),
  )
  let report = @ledger.compare_files(left, right)
  let group = report.groups[0]
  assert_eq(group.kind, @reconcile.Review)
  assert_eq(group.differences.length(), 1)
  assert_eq(group.differences[0].kind, @reconcile.Conflict)
  assert_eq(group.differences[0].name, "APP_FIELD_LOG_NOTE")
  assert_eq(group.candidates[0].review_reasons, [
    @reconcile.ApplicationIdentityConflict(
      "APP_FIELD_LOG_NOTE",
      ("FIELD_LOG", "NOTE"),
      ("FIELD", "LOG_NOTE"),
    ),
  ])
  let policies : Array[@reconcile.MergePolicy] = [
    PreserveBoth,
    PreferLeft,
    PreferRight,
  ]
  for policy in policies {
    let merged = @ledger.merge_files(left, right, policy~)
    assert_eq(merged.merge.report, report)
    assert_eq(merged.merge.decisions[0].kind, @reconcile.KeptForReview)
    assert_eq(merged.file.document.records.length(), 2)
    let result = @adx.parse_file(@adx.write_file(merged.file))
    assert_eq(result.application_names.length(), 2)
    assert_eq(result.application_names[0].program, "FIELD_LOG")
    assert_eq(result.application_names[0].name, "NOTE")
    assert_eq(result.application_names[1].program, "FIELD")
    assert_eq(result.application_names[1].name, "LOG_NOTE")
  }
}

///|
test "the same qualified application identity still permits a default merge" {
  let left = parse_log(
    "",
    (
      #|<CALL>W1AW</CALL><APP PROGRAMID="FIELD_LOG" FIELDNAME="NOTE" TYPE="S">value</APP>
    ),
  )
  let right = parse_log(
    "",
    (
      #|<CALL>W1AW</CALL><APP PROGRAMID="field_log" FIELDNAME="note" TYPE="S">value</APP>
    ),
  )
  let report = @ledger.compare_files(left, right)
  assert_eq(report.groups[0].kind, @reconcile.Exact)
  assert_eq(report.groups[0].differences.length(), 0)
  let merged = @ledger.merge_files(left, right)
  assert_eq(merged.merge.report, report)
  assert_eq(merged.merge.decisions[0].kind, @reconcile.Combined)
  assert_eq(merged.file.document.records.length(), 1)
  assert_eq(merged.file.application_names.length(), 1)
}
