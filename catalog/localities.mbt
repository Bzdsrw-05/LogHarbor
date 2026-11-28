///|
fn valid_county_name(value : String) -> Bool {
  let chars = value.to_array()
  chars.length() >= 2 &&
  is_ascii_letter(chars[0]) &&
  is_ascii_letter(chars[chars.length() - 1]) &&
  chars.all(fn(c) {
    is_ascii_letter(c) || c == ' ' || c == '.' || c == '-' || c.to_int() == 39
  })
}

///|
// The 3.1.8 machine-readable list includes Alaskan counties. For tables
// delegated to external awards sponsors, check the published local code shape.
fn valid_external_county(value : String, entity : String) -> Bool {
  match value.split_once(",") {
    Some((subdivision, county)) =>
      subdivision.length() == 2 &&
      relevant_enum(
        "Primary_Administrative_Subdivision",
        subdivision.to_owned(),
        Some(entity),
        Import,
      )
      is None &&
      valid_county_name(county.to_owned())
    None => false
  }
}

///|
fn valid_oblast_district(value : String) -> Bool {
  match value.split_once("-") {
    Some((oblast, district)) =>
      oblast.length() == 2 &&
      oblast.iter().all(is_ascii_letter) &&
      district.length() == 2 &&
      all_digits(district.to_owned())
    None => false
  }
}

///|
fn valid_external_secondary(value : String, context : String?) -> Bool {
  match context {
    Some("110") => valid_external_county(value, "110")
    Some("291") => valid_external_county(value, "291")
    Some("15" | "54" | "61" | "126" | "151" | "288") =>
      valid_oblast_district(value)
    Some("339") =>
      (value.length() == 4 || value.length() == 5 || value.length() == 6) &&
      all_digits(value)
    Some("170") => value.length() == 3 && all_digits(value)
    Some("21" | "29" | "32" | "281") => value.length() == 5 && all_digits(value)
    None =>
      valid_external_county(value, "110") ||
      valid_external_county(value, "291") ||
      valid_oblast_district(value) ||
      (value.length() >= 3 && value.length() <= 6 && all_digits(value))
    _ => false
  }
}
