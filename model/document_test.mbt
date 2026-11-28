///|
test "field lookup folds ASCII but preserves values" {
  let fields : Array[@model.Field] = [
    { name: "Call", type_code: None, value: "Ab/4", line: 7, },
  ]
  assert_eq(@model.field_value(fields, "CALL"), Some("Ab/4"))
  assert_eq(@model.canonical_name("abc-李"), "ABC-李")
}

///|
test "extension name follows delimiters and boundary rules" {
  assert_true(@model.valid_extension_name("Contest Name"))
  assert_false(@model.valid_extension_name("Contest Name "))
  assert_false(@model.valid_extension_name("Bad:Name"))
}
