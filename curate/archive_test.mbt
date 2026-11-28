///|
fn fixture() -> @adx.AdxFile raise {
  @adx.parse_file(
    (
      #|<ADX><HEADER><ADIF_VER>3.1.8</ADIF_VER><PROGRAMID>MARSHAL</PROGRAMID>
      #|<USERDEF FIELDID="1" TYPE="S">COLOR</USERDEF>
      #|<USERDEF FIELDID="2" TYPE="S">ROOM</USERDEF>
      #|</HEADER><RECORDS>
      #|<RECORD><QSO_DATE>20240229</QSO_DATE><STATION_CALLSIGN>ZL2OK</STATION_CALLSIGN><CALL>VK1ABC</CALL>
      #|<FREQ>14.210</FREQ><MODE>SSB</MODE><USERDEF FIELDNAME="COLOR">green</USERDEF>
      #|<NOTES_INTL>temporary &amp; private</NOTES_INTL></RECORD>
      #|<RECORD><QSO_DATE>20240301</QSO_DATE><STATION_CALLSIGN>ZL2OK</STATION_CALLSIGN><CALL>VK3ABC</CALL>
      #|<BAND>40M</BAND><MODE>SSB</MODE><USERDEF FIELDNAME="ROOM">back room</USERDEF></RECORD>
      #|<RECORD><QSO_DATE>20240302</QSO_DATE><STATION_CALLSIGN>VK3WL</STATION_CALLSIGN><CALL>VK2ABC</CALL>
      #|<BAND>20M</BAND><MODE>SSB</MODE><NOTES_INTL>private</NOTES_INTL>
      #|<APP PROGRAMID="FIELD_STATION" FIELDNAME="RIG_NOTE" TYPE="S">public</APP>
      #|<APP PROGRAMID="FIELD_STATION" FIELDNAME="RIG_PASSWORD" TYPE="S">password</APP></RECORD>
      #|<RECORD><QSO_DATE>20240303</QSO_DATE><STATION_CALLSIGN>VK3WL</STATION_CALLSIGN><CALL>VK1ABC</CALL>
      #|<BAND>20M</BAND><MODE>SSB</MODE></RECORD></RECORDS></ADX>
    ),
  )
}

///|
fn get_archive(
  result : Result[@curate.Archive, @curate.CurateError],
) -> @curate.Archive raise {
  match result {
    Ok(archive) => archive
    Err(error) => fail(@debug.to_string(error))
  }
}

///|
test "selectors compose, include endpoints and infer a missing BAND from FREQ" {
  let selection : @curate.Selection = {
    date_from: Some("20240229"),
    date_through: Some("20240302"),
    stations: ["zl2ok", "Vk3wL"],
    call_prefixes: ["vk1", "VK2"],
    bands: ["20m"],
    modes: ["ssb"],
  }
  let result = get_archive(
    @curate.select(fixture(), selection~, group_by=Station),
  )
  assert_eq(result.source_indices, [0, 2])
  assert_eq(result.preview.input_records, 4)
  assert_eq(result.preview.selected_records, 2)
  assert_eq(result.preview.groups, [
    { key: "VK3WL", source_indices: [2], },
    { key: "ZL2OK", source_indices: [0], },
  ])
  assert_eq(
    @model.field_value(result.file.document.records[0], "CALL"),
    Some("VK1ABC"),
  )
  assert_eq(result.file.application_names[0].record, 1)
}

///|
test "allowlist keeps dependent user definitions and remaps APP field ordinals" {
  let selection = {
    ..@curate.Selection::all(),
    bands: ["20M"],
    date_through: Some("20240302"),
  }
  let redaction : @curate.Redaction = {
    allow_fields: Some([
      "ADIF_VER", "CALL", "COLOR", "APP_FIELD_STATION_RIG_NOTE",
    ]),
    drop_fields: [],
    drop_unused_definitions: false,
  }
  let result = get_archive(
    @curate.select(fixture(), selection~, redaction~, group_by=Station),
  )
  assert_eq(result.source_indices, [0, 2])
  assert_eq(result.preview.groups, [
    { key: "", source_indices: [0], },
    { key: "", source_indices: [2], },
  ])
  assert_eq(result.file.document.header.map(fn(field) { field.name }), [
    "ADIF_VER", "USERDEF1",
  ])
  assert_eq(result.file.document.records[0].map(fn(field) { field.name }), [
    "CALL", "COLOR",
  ])
  assert_eq(result.file.application_names, [
    { record: 1, field: 1, program: "FIELD_STATION", name: "RIG_NOTE", },
  ])
  assert_true(result.preview.redacted_fields.contains(("NOTES_INTL", 2)))
  assert_true(result.preview.redacted_fields.contains(("USERDEF2", 1)))
  let xml = @adx.write_file(result.file)
  assert_false(xml.contains("back room"))
  assert_false(xml.contains("private"))
  assert_false(xml.contains("password"))
  let reparsed = @adx.parse_file(xml)
  assert_eq(reparsed.application_names, result.file.application_names)
}

///|
test "drop applies in header as well as records while keeping used declarations" {
  let redaction = {
    ..@curate.Redaction::keep_all(),
    drop_fields: ["programid", "room"],
    drop_unused_definitions: true,
  }
  let result = get_archive(@curate.select(fixture(), redaction~, group_by=Band))
  assert_eq(result.preview.redacted_fields, [
    ("PROGRAMID", 1),
    ("ROOM", 1),
    ("USERDEF2", 1),
  ])
  assert_eq(result.preview.groups.map(fn(group) { group.key }), ["20M", "40M"])
  assert_eq(@model.field_value(result.file.document.header, "PROGRAMID"), None)
  assert_eq(
    @model.field_value(result.file.document.header, "USERDEF1"),
    Some("COLOR"),
  )
}

///|
test "explicitly dropping a required definition fails with its dependent field" {
  let redaction = {
    ..@curate.Redaction::keep_all(),
    drop_fields: ["userdef1"],
  }
  match @curate.select(fixture(), redaction~) {
    Err(DefinitionDependency("COLOR", "USERDEF1")) => ()
    _ => fail("expected a retained field's definition to be required")
  }
}

///|
test "selection and explicit projection reject malformed configuration" {
  let invalid_date = {
    ..@curate.Selection::all(),
    date_from: Some("20230229"),
  }
  assert_true(
    @curate.select(fixture(), selection=invalid_date)
    is Err(InvalidSelection("date_from")),
  )
  let reversed = {
    ..@curate.Selection::all(),
    date_from: Some("20240229"),
    date_through: Some("20240228"),
  }
  assert_true(
    @curate.select(fixture(), selection=reversed) is Err(InvalidSelection(_)),
  )
  let bad_name = {
    ..@curate.Redaction::keep_all(),
    drop_fields: ["MODE:FREQ"],
  }
  assert_true(
    @curate.select(fixture(), redaction=bad_name)
    is Err(InvalidFieldName("MODE:FREQ")),
  )
  let empty = { ..@curate.Redaction::keep_all(), allow_fields: Some([]), }
  assert_true(
    @curate.select(fixture(), redaction=empty) is Err(EmptyProjectedRecord(0)),
  )
}

///|
test "invalid sidecars are detected before any report is returned" {
  let file = fixture()
  let duplicate = {
    ..file,
    application_names: [file.application_names[0], file.application_names[0]],
  }
  assert_true(@curate.select(duplicate) is Err(InvalidApplication(2, 6)))
  let mismatched = {
    ..file,
    application_names: [{ ..file.application_names[0], name: "WRONG", }],
  }
  assert_true(@curate.select(mismatched) is Err(InvalidApplication(2, 6)))
}

///|
test "empty selections can produce an empty interoperable ADX archive" {
  let selection = { ..@curate.Selection::all(), modes: ["FT8"], }
  let redaction = {
    ..@curate.Redaction::keep_all(),
    drop_unused_definitions: true,
  }
  let result = get_archive(
    @curate.select(fixture(), selection~, redaction~, group_by=Year),
  )
  assert_eq(result.source_indices, [])
  assert_eq(result.preview.groups, [])
  assert_eq(result.preview.redacted_fields, [("USERDEF1", 1), ("USERDEF2", 1)])
  assert_eq(@adx.parse(@adx.write_file(result.file)).records.length(), 0)
}

///|
test "ADX app punctuation survives archive and is individually redactable" {
  let source =
    #|<ADX><HEADER/><RECORDS><RECORD><CALL>W1AW</CALL><APP PROGRAMID="CO: TOOL" FIELDNAME="NOTE, (A)&amp;B" TYPE="S">secret</APP></RECORD></RECORDS></ADX>
  let file = @adx.parse_file(source)
  let name = "app_co: tool_note, (a)&b"
  let roundtrip = @adx.parse_file(
    @adx.write_file(get_archive(@curate.select(file)).file),
  )
  assert_eq(roundtrip.application_names, file.application_names)
  let redaction = { ..@curate.Redaction::keep_all(), drop_fields: [name], }
  let projected = get_archive(@curate.select(file, redaction~))
  assert_true(projected.file.application_names.is_empty())
  assert_eq(projected.preview.redacted_fields, [("APP_CO: TOOL_NOTE, (A)&B", 1)])
  assert_eq(projected.file.document.records[0][0].value, "W1AW")

  let mismatched = { ..file, application_names: [], }
  assert_true(@curate.select(mismatched) is Err(InvalidApplication(0, 1)))
  let absent : @adx.AdxFile = {
    document: { header: [], records: [], },
    application_names: [],
  }
  assert_true(@curate.select(absent, redaction~) is Err(InvalidFieldName(_)))
}

///|
test "separate ADX identities cannot be targeted through an ambiguous flattened name" {
  let source =
    #|<ADX><HEADER/><RECORDS><RECORD><CALL>W1AW</CALL><APP PROGRAMID="CO:" FIELDNAME="TOOL_NOTE" TYPE="S">a</APP></RECORD><RECORD><CALL>W2AW</CALL><APP PROGRAMID="CO:_TOOL" FIELDNAME="NOTE" TYPE="S">b</APP></RECORD></RECORDS></ADX>
  let file = @adx.parse_file(source)
  let result = get_archive(@curate.select(file))
  assert_eq(result.file.application_names, file.application_names)
  let redaction = {
    ..@curate.Redaction::keep_all(),
    drop_fields: ["APP_CO:_TOOL_NOTE"],
  }
  assert_true(
    @curate.select(file, redaction~)
    is Err(AmbiguousApplicationName("APP_CO:_TOOL_NOTE")),
  )
}
