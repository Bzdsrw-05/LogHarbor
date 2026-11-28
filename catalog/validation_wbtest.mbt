///|
fn field(name : String, value : String, type_code? : String) -> @model.Field {
  { name, value, type_code, line: 10, }
}

///|
test "official catalog table sizes and representative records" {
  assert_eq(field_specs.length(), 186)
  assert_true(known_field("qso_date"))
  assert_true(known_field("MY_LAT"))
  assert_true(known_field("USERDEF020"))
  assert_false(known_field("USERDEF0"))
  assert_true(adx_only_field("my_name_intl"))
  assert_true(adx_only_field("Address_Intl"))
  assert_false(adx_only_field("APP_extension_TEST_INTL"))
  assert_false(adx_only_field("UNKNOWN_INTL"))
  assert_false(adx_only_field("COMMENT"))
  assert_true(enum_values.contains(("Band", "20M")))
  assert_true(enum_values.contains(("Mode", "C4FM")))
  assert_true(enum_values.contains(("Submode", "FT4")))
  assert_true(enum_values.contains(("Submode", "VARA SATELLITE")))
  assert_true(
    enum_values.contains(("Primary_Administrative_Subdivision", "ON")),
  )
}

///|
test "decimal matching and inclusive published band boundaries" {
  assert_eq(band_for_frequency(".1357"), Some("2190M"))
  assert_eq(band_for_frequency("014.35000"), Some("20M"))
  assert_eq(band_for_frequency("14.35000000000000000001"), None)
  assert_eq(band_for_frequency("54.0000001"), None)
  assert_eq(band_for_frequency("54.000001"), Some("5M"))
  assert_true(decimal_equal("-0.00", ".0"))
  assert_false(decimal_equal(".", "0"))
  assert_false(decimal_equal("1e3", "1000"))
  assert_false(decimal_equal("0.0000000000000000001", "0"))
}

///|
test "standard calendar validation and bounds" {
  let doc : @model.Document = {
    header: [
      field("ADIF_VER", "3.1.8"),
      field("CREATED_TIMESTAMP", "20240229 230101"),
    ],
    records: [
      [
        field("QSO_DATE", "20240229"),
        field("TIME_ON", "2359"),
        field("ANT_AZ", "360"),
      ],
      [
        field("QSO_DATE", "20230229"),
        field("TIME_ON", "2401"),
        field("AGE", "120.01"),
      ],
    ],
  }
  let issues = validate(doc)
  assert_eq(issues.map(fn(issue) { issue.code }), [
    InvalidValue,
    InvalidValue,
    OutsideRange,
  ])
  assert_true(
    issues.all(fn(issue) { issue.record == Some(1) && issue.line == 10 }),
  )
}

///|
test "record dependencies and jurisdiction" {
  let doc : @model.Document = {
    header: [],
    records: [
      [
        field("MODE", "MFSK"),
        field("SUBMODE", "FT4"),
        field("DXCC", "001"),
        field("STATE", "ON"),
      ],
      [
        field("MODE", "SSB"),
        field("SUBMODE", "FT4"),
        field("DXCC", "291"),
        field("STATE", "ON"),
        field("BAND", "40m"),
        field("FREQ", "14.2"),
        field("GRIDSQUARE_EXT", "mm"),
        field("QSO_DATE", "20250102"),
        field("QSO_DATE_OFF", "20250101"),
      ],
    ],
  }
  let issues = validate(doc)
  assert_eq(issues.map(fn(issue) { issue.field }), [
    "SUBMODE", "STATE", "BAND", "GRIDSQUARE_EXT", "QSO_DATE_OFF",
  ])
  assert_true(issues.all(fn(issue) { issue.code is InvalidContext }))
}

///|
test "user-defined data and application types are tracked across records" {
  let doc : @model.Document = {
    header: [
      field("USERDEF1", "ClubAge,{0:200}", type_code="N"),
      field("USERDEF2", "TShirt,{S,M,L}", type_code="E"),
      field("USERDEF3", "CALL", type_code="S"),
    ],
    records: [
      [
        field("ClubAge", "7.5"),
        field("tshirt", "m"),
        field("APP_log_OPER", "Y", type_code="B"),
      ],
      [
        field("TShirt", "XL"),
        field("ClubAge", "201"),
        field("APP_LOG_oper", "missing"),
      ],
    ],
  }
  let issues = validate(doc)
  assert_eq(issues.map(fn(issue) { issue.code }), [
    InvalidDefinition,
    InvalidEnumeration,
    OutsideRange,
    InvalidType,
  ])
  assert_eq(issues.map(fn(issue) { issue.record }), [
    None,
    Some(1),
    Some(1),
    Some(1),
  ])
}

///|
test "compatibility preserves deprecated fields for import" {
  let doc : @model.Document = {
    header: [],
    records: [
      [
        field("VE_PROV", "ON"),
        field("MODE", "C4FM"),
        field("PROGRAMID", "misplaced"),
      ],
    ],
  }
  let issues = validate(doc)
  assert_eq(issues.map(fn(issue) { issue.code }), [MisplacedField])
  let exported = validate(doc, direction=Export)
  assert_eq(exported.map(fn(issue) { issue.code }), [
    ImportOnly,
    ImportOnly,
    MisplacedField,
  ])
}

///|
test "custom identifiers remain interoperable string fields" {
  let doc : @model.Document = {
    header: [],
    records: [
      [field("CONTEST_ID", "LOCAL-CLUB"), field("SUBMODE", "NEW-VARIANT")],
    ],
  }
  assert_eq(validate(doc).length(), 0)
}

///|
test "section codes can span several DXCC entities and historical boundaries" {
  let doc : @model.Document = {
    header: [],
    records: [
      [field("DXCC", "515"), field("ARRL_SECT", "PAC")],
      [field("DXCC", "202"), field("ARRL_SECT", "PR")],
      [field("DXCC", "105"), field("ARRL_SECT", "VI")],
      [
        field("DXCC", "001"),
        field("ARRL_SECT", "ON"),
        field("QSO_DATE", "20120831"),
      ],
      [
        field("DXCC", "001"),
        field("ARRL_SECT", "ON"),
        field("QSO_DATE", "20120901"),
      ],
      [field("DXCC", "0"), field("REGION", "KO"), field("QSO_DATE", "20180120")],
      [field("DXCC", "0"), field("REGION", "KO"), field("QSO_DATE", "20180121")],
      [field("DXCC", "291"), field("ARRL_SECT", "PAC")],
    ],
  }
  let issues = validate(doc)
  assert_eq(issues.map(fn(issue) { issue.record }), [Some(4), Some(6), Some(7)])
  assert_eq(issues.map(fn(issue) { issue.code }), [
    InvalidHistory,
    InvalidHistory,
    InvalidContext,
  ])
}

///|
test "VUCC validates edge and corner positions at both supported precisions" {
  let doc : @model.Document = {
    header: [],
    records: [
      [
        field("VUCC_GRIDS", "EM98,FM08,EM97,FM07"),
        field("GRIDSQUARE", "EM97AB"),
      ],
      [field("my_vucc_grids", "IO83ug,IO83uf")],
      [field("VUCC_GRIDS", "RJ90,AJ00")],
      [field("VUCC_GRIDS", "EM99,FM09,EM98,FM08")],
      [field("VUCC_GRIDS", "IO83,IO84AA")],
      [field("VUCC_GRIDS", "EM98,FM07")],
      [field("VUCC_GRIDS", "EM98,FM08,EM97,EM97")],
      [field("VUCC_GRIDS", "EM98,FM08"), field("GRIDSQUARE", "EM77AB")],
    ],
  }
  assert_eq(validate(doc).map(fn(issue) { issue.record }), [
    Some(4),
    Some(5),
    Some(6),
  ])
  assert_eq(validate(doc, direction=Export).map(fn(issue) { issue.record }), [
    Some(4),
    Some(5),
    Some(6),
    Some(7),
  ])
}

///|
test "QSL date context honors status and legacy import-only confirmation" {
  let doc : @model.Document = {
    header: [],
    records: [
      [field("QSLRDATE", "20250729"), field("QSL_RCVD", "v")],
      [field("lotw_qslsdate", "20240229"), field("LOTW_QSL_SENT", "q")],
      [field("DCL_QSLRDATE", "20250614"), field("DCL_QSL_RCVD", "r")],
      [field("EQSL_QSLSDATE", "20250614")],
      [field("QSLRDATE", "20230229")],
    ],
  }
  assert_eq(validate(doc).map(fn(issue) { issue.code }), [
    InvalidContext,
    InvalidContext,
    InvalidValue,
  ])
  let export_issues = validate(doc, direction=Export)
  assert_eq(export_issues.map(fn(issue) { issue.code }), [
    ImportOnly,
    InvalidContext,
    InvalidContext,
    InvalidContext,
    InvalidValue,
  ])
}

///|
test "historic antenna angle spellings are accepted on import only" {
  let doc : @model.Document = {
    header: [],
    records: [
      [field("ANT_AZ", "370"), field("ANT_EL", "100")],
      [field("ANT_AZ", "360"), field("ANT_EL", "-90")],
    ],
  }
  assert_eq(validate(doc).length(), 0)
  assert_eq(validate(doc, direction=Export).map(fn(issue) { issue.code }), [
    OutsideRange,
    OutsideRange,
  ])
}

///|
test "time without seconds cannot prove a conflicting same-minute QSO end" {
  let doc : @model.Document = {
    header: [],
    records: [
      [
        field("QSO_DATE", "20250510"),
        field("QSO_DATE_OFF", "20250510"),
        field("TIME_ON", "120030"),
        field("TIME_OFF", "1200"),
      ],
      [
        field("QSO_DATE", "20250510"),
        field("QSO_DATE_OFF", "20250510"),
        field("TIME_ON", "120030"),
        field("TIME_OFF", "120001"),
      ],
      [
        field("QSO_DATE", "20250510"),
        field("TIME_ON", "235900"),
        field("TIME_OFF", "1200"),
      ],
    ],
  }
  assert_eq(validate(doc).map(fn(issue) { issue.record }), [Some(1)])
}

///|
test "application extensions in a header are misplaced" {
  let doc : @model.Document = {
    header: [field("APP_CABELLO_EXTENSION", "x")],
    records: [[field("APP_CABELLO_EXTENSION", "Y", type_code="B")]],
  }
  assert_eq(validate(doc).map(fn(issue) { issue.code }), [MisplacedField])
}

///|
test "externally maintained county identifiers honor each DXCC code format" {
  let doc : @model.Document = {
    header: [],
    records: [
      [field("CNTY", "MA,Franklin"), field("DXCC", "291")],
      [field("MY_CNTY", "HI,Hawaii"), field("MY_DXCC", "110")],
      [field("CNTY", "AK,Aleutians East"), field("DXCC", "006")],
      [field("CNTY", "AB-01"), field("DXCC", "015")],
      [field("CNTY", "CH-01"), field("DXCC", "288")],
      [field("CNTY", "010101"), field("DXCC", "339")],
      [field("CNTY", "001"), field("DXCC", "170")],
      [field("CNTY", "33024"), field("DXCC", "281")],
      [field("CNTY", "MA,Franklin"), field("DXCC", "339")],
      [field("CNTY", "AA,Unknown"), field("DXCC", "291")],
      [field("USACA_COUNTIES", "MA,Franklin:MA,Hampshire")],
      [field("USACA_COUNTIES", "MA,Franklin:ZZ,Hampshire")],
    ],
  }
  assert_eq(validate(doc).map(fn(issue) { issue.record }), [
    Some(8),
    Some(9),
    Some(11),
  ])
}

///|
test "qualified ADX application addresses keep flattened lookalikes independent" {
  let doc : @model.Document = {
    header: [],
    records: [
      [
        field("APP_A_B_C", "Y", type_code="B"),
        field("APP_A_B_C", "20250102", type_code="D"),
        field("APP__LOGGER_TITLE", "sample", type_code="S"),
      ],
      [
        field("APP_A_B_C", "2345", type_code="T"),
        field("APP_A_B_C", "20250103", type_code="D"),
      ],
    ],
  }
  let issues = validate(doc, application_name=fn(_, offset) {
    match offset {
      0 => Some(("a_b", "c"))
      1 => Some(("a", "b_c"))
      _ => Some(("_logger", "title"))
    }
  })
  assert_eq(issues.map(fn(issue) { issue.code }), [InvalidType])
  assert_eq(issues.map(fn(issue) { issue.record }), [Some(1)])
}
