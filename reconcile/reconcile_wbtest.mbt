///|
fn sample_field(
  name : String,
  value : String,
  line~ : Int32 = 1,
) -> @model.Field {
  { name, value, line, type_code: None, }
}

///|
fn sample_qso(
  time : String,
  call~ : String = "N0QSO",
  date~ : String = "20240229",
  line~ : Int32 = 1,
) -> Array[@model.Field] {
  [
    sample_field("CALL", call, line~),
    sample_field("QSO_DATE", date, line~),
    sample_field("TIME_ON", time, line~),
    sample_field("BAND", "20M", line~),
    sample_field("MODE", "SSB", line~),
  ]
}

///|
test "station fallback and exact ADIF frequency recover the same QSO identity" {
  let first = sample_qso("102030", call="n0qso/p", line=8)
  first.push(sample_field("OPERATOR", "N1LOG", line=9))
  first.push(sample_field("FREQ", "014.0740", line=9))
  let second = [
    sample_field("call", "N0QSO/P", line=16),
    sample_field("QSO_DATE", "20240229", line=16),
    sample_field("TIME_ON", "102030", line=16),
    { name: "FREQ", type_code: Some("N"), value: "14.074", line: 17, },
    sample_field("MODE", "ssb", line=17),
    sample_field("STATION_CALLSIGN", "n1log", line=17),
  ]
  let other = sample_qso("102030", call="N0QSO")
  let report = analyze([first], [second, other]).unwrap()
  assert_eq(report.right_only, [1])
  assert_eq(report.groups.length(), 1)
  assert_eq(report.groups[0].kind, Exact)
  let frequency = report.groups[0].differences
    .iter()
    .find_first(change => change.name == "FREQ")
    .unwrap()
  assert_eq(frequency.kind, Equivalent)
  let merged = merge([first], [second, other]).unwrap()
  assert_eq(merged.records.length(), 2)
  assert_eq(merged.decisions[0].kind, Combined)
  assert_eq(merged.provenance[0].sources, [
    { side: Left, index: 0, line: 8, },
    { side: Right, index: 0, line: 16, },
  ])
  let freq = @model.find_field(merged.records[0], "FREQ").unwrap()
  assert_eq(freq.type_code, Some("N"))
  let origin = merged.provenance[0].fields
    .iter()
    .find_first(info => info.name == "FREQ")
    .unwrap()
  assert_eq(origin.sources, [
    { side: Left, index: 0, line: 9, },
    { side: Right, index: 0, line: 17, },
  ])
}

///|
test "UTC tolerance crosses leap day with a disclosed start-time conflict" {
  let first = sample_qso("235959")
  let second = sample_qso("000001", date="20240301")
  let exact = analyze([first], [second]).unwrap()
  assert_eq(exact.left_only, [0])
  assert_eq(exact.right_only, [0])
  let options = { ..default_options(), tolerance_seconds: 2, }
  let tolerant = analyze([first], [second], options~).unwrap()
  assert_eq(tolerant.groups[0].kind, Near)
  assert_eq(tolerant.groups[0].candidates[0].gap_seconds, 2)
  let safe = merge([first], [second], options~).unwrap()
  assert_eq(safe.records.length(), 2)
  assert_eq(safe.decisions[0].conflicts, ["QSO_DATE", "TIME_ON"])
  let accepted = merge([first], [second], options~, policy=PreferRight).unwrap()
  assert_eq(accepted.records.length(), 1)
  assert_eq(
    @model.field_value(accepted.records[0], "QSO_DATE"),
    Some("20240301"),
  )
  assert_eq(@model.field_value(accepted.records[0], "TIME_ON"), Some("000001"))
  assert_eq(accepted.decisions[0].conflicts, ["QSO_DATE", "TIME_ON"])
}

///|
test "minute precision and missing submode remain review-only" {
  let first = sample_qso("1020")
  let second = sample_qso("102059")
  second.push(sample_field("SUBMODE", "USB"))
  let merged = merge([first], [second], policy=PreferLeft).unwrap()
  assert_eq(merged.records, [first, second])
  assert_eq(merged.report.groups[0].kind, Review)
  assert_eq(merged.report.groups[0].candidates[0].review_reasons, [
    MinutePrecision,
    SubmodeUnknown,
  ])
  assert_eq(merged.decisions[0].kind, KeptForReview)
}

///|
test "distinct explicit stations and submodes remain separate" {
  let station_a = sample_qso("102030")
  station_a.push(sample_field("STATION_CALLSIGN", "N1LOG"))
  let station_b = sample_qso("102030")
  station_b.push(sample_field("STATION_CALLSIGN", "N2LOG"))
  let left = sample_qso("102030", call="N2QSO")
  left.push(sample_field("SUBMODE", "LSB"))
  let right = sample_qso("102030", call="N2QSO")
  right.push(sample_field("SUBMODE", "USB"))
  let report = analyze([station_a, left], [station_b, right]).unwrap()
  assert_true(report.groups.is_empty())
  assert_eq(report.left_only, [0, 1])
  assert_eq(report.right_only, [0, 1])
}

///|
test "a chain of competing pairs produces one connected ambiguity group" {
  let first = [sample_qso("120000"), sample_qso("120020")]
  let second = [sample_qso("120010"), sample_qso("120030")]
  let options = { ..default_options(), tolerance_seconds: 10, }
  let result = merge(first, second, options~, policy=PreferLeft).unwrap()
  let group = result.report.groups[0]
  assert_eq(result.report.groups.length(), 1)
  assert_eq(group.kind, Ambiguous)
  assert_eq(group.left, [0, 1])
  assert_eq(group.right, [0, 1])
  assert_eq(
    group.candidates.map(candidate => (candidate.left, candidate.right)),
    [(0, 0), (1, 0), (1, 1)],
  )
  assert_eq(result.decisions[0].kind, KeptAmbiguous)
  assert_eq(result.records, [first[0], first[1], second[0], second[1]])
}

///|
test "field conflicts retain both records while explicit preference resolves them" {
  let first = sample_qso("120000")
  first.push(sample_field("COMMENT", "Log A", line=5))
  first.push(sample_field("APP_LOG_A_TAG", "keep", line=5))
  let second = sample_qso("120000")
  second.push(sample_field("COMMENT", "Log B", line=9))
  second.push(sample_field("APP_LOG_B_TAG", "keep too", line=9))
  let untouched = merge([first], [second]).unwrap()
  assert_eq(untouched.records, [first, second])
  assert_eq(untouched.decisions[0].kind, KeptConflicting)
  let adopted = merge([first], [second], policy=PreferRight).unwrap()
  assert_eq(adopted.decisions[0].conflicts, ["COMMENT"])
  assert_eq(@model.field_value(adopted.records[0], "COMMENT"), Some("Log B"))
  assert_eq(
    @model.field_value(adopted.records[0], "APP_LOG_A_TAG"),
    Some("keep"),
  )
  assert_eq(
    @model.field_value(adopted.records[0], "APP_LOG_B_TAG"),
    Some("keep too"),
  )
  assert_eq(adopted.provenance[0].fields[5].sources, [
    { side: Right, index: 0, line: 9, },
  ])
}

///|
test "invalid or incomplete identities are retained with explanations" {
  let incomplete = [sample_field("COMMENT", "Independently preserved", line=12)]
  let invalid_date = sample_qso("120000", date="20230229", line=15)
  let duplicate = sample_qso("120000", line=19)
  duplicate.push(sample_field("time_on", "120005", line=20))
  let mismatch = sample_qso("120000", line=22)
  mismatch.push(sample_field("FREQ", "7.040", line=22))
  let records = [incomplete, invalid_date, duplicate, mismatch]
  let result = merge(records, []).unwrap()
  assert_eq(result.records, records)
  assert_eq(result.report.left_only, [0, 1, 2, 3])
  assert_eq(result.report.identity_issues.map(issue => issue.field), [
    "CALL", "QSO_DATE", "TIME_ON", "BAND",
  ])
  assert_eq(result.report.identity_issues.map(issue => issue.source.line), [
    12, 15, 19, 22,
  ])
}

///|
test "second precision cannot exhaust the budget on earlier nonmatches" {
  let incoming = Array::makei(60, second => {
    let zero = if second < 10 { "0" } else { "" }
    sample_qso("1200\{zero}\{second}")
  })
  let options = { ..default_options(), max_pair_checks: 1, }
  let result = analyze([sample_qso("120059")], incoming, options~).unwrap()
  assert_eq(result.checked_pairs, 1)
  assert_eq(result.groups[0].right, [59])
  assert_eq(result.right_only.length(), 59)
}

///|
test "bounded candidate search fails before any incomplete merge can be returned" {
  let first = sample_qso("120000")
  let second = first.copy()
  let options = { ..default_options(), max_pair_checks: 1, }
  assert_true(merge([first], [first, second], options~) is Err(PairLimit(1)))
  let tiny = { ..default_options(), max_records: 2, }
  assert_true(
    analyze([first], [first, second], options=tiny) is Err(RecordLimit(2)),
  )
  let invalid = { ..default_options(), tolerance_seconds: -1, }
  assert_true(
    analyze([first], [second], options=invalid) is Err(InvalidOptions(_)),
  )
}

///|
test "indexed matching compares only nearby entries sharing the ADIF key" {
  let left = Array::makei(700, index => {
    sample_qso("120000", call="N0QSO\{index}")
  })
  let right = Array::makei(700, index => {
    sample_qso("120000", call="N0QSO\{699 - index}")
  })
  let options = { ..default_options(), max_pair_checks: 700, }
  let report = analyze(left, right, options~).unwrap()
  assert_eq(report.checked_pairs, 700)
  assert_eq(report.groups.length(), 700)
  assert_eq(report.groups[699].left, [699])
  assert_eq(report.groups[699].right, [0])
}
