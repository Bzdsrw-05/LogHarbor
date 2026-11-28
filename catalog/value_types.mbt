///|
fn digits_at(chars : Array[Char], start : Int32, count : Int32) -> Int32? {
  let mut number = 0
  for index = start; index < start + count; index = index + 1 {
    guard index < chars.length() else { return None }
    let char = chars[index]
    guard is_digit(char) else { return None }
    number = number * 10 + char.to_int() - '0'.to_int()
  }
  Some(number)
}

///|
fn valid_date(value : String) -> Bool {
  let chars = value.to_array()
  guard chars.length() == 8 else { return false }
  guard (digits_at(chars, 0, 4), digits_at(chars, 4, 2), digits_at(chars, 6, 2))
    is (Some(year), Some(month), Some(day)) else {
    return false
  }
  guard year >= 1930 && month >= 1 && month <= 12 && day >= 1 else {
    return false
  }
  let month_days = match month {
    4 | 6 | 9 | 11 => 30
    2 if year % 400 == 0 || (year % 4 == 0 && year % 100 != 0) => 29
    2 => 28
    _ => 31
  }
  day <= month_days
}

///|
fn valid_time(value : String) -> Bool {
  let chars = value.to_array()
  guard chars.length() == 4 || chars.length() == 6 else { return false }
  guard (digits_at(chars, 0, 2), digits_at(chars, 2, 2))
    is (Some(hour), Some(minute)) else {
    return false
  }
  hour <= 23 &&
  minute <= 59 &&
  (
    chars.length() == 4 ||
    (digits_at(chars, 4, 2) is Some(second) && second <= 59)
  )
}

///|
fn valid_version(value : String) -> Bool {
  match value.split(".").map(fn(part) { part.to_owned() }).collect() {
    [epoch, major, minor] =>
      all_digits(epoch) &&
      major.length() == 1 &&
      all_digits(major) &&
      minor.length() == 1 &&
      all_digits(minor)
    _ => false
  }
}

///|
fn valid_timestamp(value : String) -> Bool {
  match value.split(" ").map(fn(part) { part.to_owned() }).collect() {
    [date, time] => valid_date(date) && time.length() == 6 && valid_time(time)
    _ => false
  }
}

///|
fn ascii_printable(char : Char) -> Bool {
  char >= ' ' && char <= '~'
}

///|
fn valid_text(value : String, international : Bool, multiline : Bool) -> Bool {
  let mut waiting_lf = false
  for char in value {
    if waiting_lf {
      if char != '\n' {
        return false
      }
      waiting_lf = false
    } else if char == '\r' {
      if !multiline {
        return false
      }
      waiting_lf = true
    } else if char == '\n' {
      if !multiline {
        return false
      }
    } else if !international && !ascii_printable(char) {
      return false
    }
  }
  !waiting_lf
}

///|
fn valid_square(value : String) -> Bool {
  let chars = @model.canonical_name(value).to_array()
  let size = chars.length()
  if size != 2 && size != 4 && size != 6 && size != 8 {
    return false
  }
  for i, char in chars {
    let valid = match i {
      0 | 1 => char >= 'A' && char <= 'R'
      4 | 5 => char >= 'A' && char <= 'X'
      _ => is_digit(char)
    }
    if !valid {
      return false
    }
  }
  true
}

///|
fn valid_square_extension(value : String) -> Bool {
  match @model.canonical_name(value).to_array() {
    [a, b] => a >= 'A' && a <= 'X' && b >= 'A' && b <= 'X'
    [a, b, c, d] =>
      a >= 'A' && a <= 'X' && b >= 'A' && b <= 'X' && is_digit(c) && is_digit(d)
    _ => false
  }
}

///|
fn valid_location(value : String, field_name : String) -> Bool {
  let chars = @model.canonical_name(value).to_array()
  guard chars.length() == 11 && chars[4] == ' ' && chars[7] == '.' else {
    return false
  }
  let latitude = chars[0] == 'N' || chars[0] == 'S'
  let longitude = chars[0] == 'E' || chars[0] == 'W'
  if !(latitude || longitude) ||
    ((field_name == "LAT" || field_name == "MY_LAT") && !latitude) ||
    ((field_name == "LON" || field_name == "MY_LON") && !longitude) {
    return false
  }
  guard (digits_at(chars, 1, 3), digits_at(chars, 5, 2), digits_at(chars, 8, 3))
    is (Some(degrees), Some(minutes), Some(thousandths)) else {
    return false
  }
  let maximum = if latitude { 90 } else { 180 }
  degrees <= maximum &&
  minutes <= 59 &&
  (degrees < maximum || (minutes == 0 && thousandths == 0))
}

///|
fn valid_iota(value : String) -> Bool {
  match
    @model.canonical_name(value)
    .split("-")
    .map(fn(part) { part.to_owned() })
    .collect() {
    [continent, group] =>
      enum_values.contains(("Continent", continent)) &&
      group.length() == 3 &&
      all_digits(group) &&
      group != "000"
    _ => false
  }
}

///|
fn valid_pota(value : String) -> Bool {
  let parts = value.split("@").map(fn(part) { part.to_owned() }).collect()
  let park = match parts {
    [park] => park
    [park, subdivision] => {
      guard (match
        subdivision.split("-").map(fn(part) { part.to_owned() }).collect() {
        [country, locality] =>
          country.length() == 2 &&
          country.iter().all(is_ascii_letter) &&
          locality.length() >= 1 &&
          locality.length() <= 3 &&
          locality.iter().all(is_ascii_word)
        _ => false
      }) else {
        return false
      }
      park
    }
    _ => return false
  }
  match park.split("-").map(fn(part) { part.to_owned() }).collect() {
    [prefix, serial] =>
      prefix.length() >= 1 &&
      prefix.length() <= 4 &&
      prefix.iter().all(is_ascii_word) &&
      (serial.length() == 4 || serial.length() == 5) &&
      all_digits(serial)
    _ => false
  }
}

///|
fn valid_sota(value : String) -> Bool {
  match value.split("/").map(fn(part) { part.to_owned() }).collect() {
    [association, summit] =>
      !association.is_empty() &&
      association.iter().all(is_ascii_word) &&
      (match summit.split("-").map(fn(part) { part.to_owned() }).collect() {
        [region, serial] =>
          !region.is_empty() &&
          region.iter().all(is_ascii_word) &&
          serial.length() == 3 &&
          all_digits(serial)
        _ => false
      })
    _ => false
  }
}

///|
fn valid_wwff(value : String) -> Bool {
  match
    @model.canonical_name(value)
    .split("-")
    .map(fn(part) { part.to_owned() })
    .collect() {
    [prefix, number] =>
      prefix.length() >= 3 &&
      prefix.length() <= 6 &&
      prefix.has_suffix("FF") &&
      prefix.iter().all(is_ascii_word) &&
      number.length() == 4 &&
      all_digits(number)
    _ => false
  }
}

///|
fn valid_list(
  value : String,
  separator : String,
  item : (String) -> Bool,
) -> Bool {
  !value.is_empty() &&
  value.split(separator).all(fn(part) { item(part.to_owned()) })
}

///|
fn valid_integer(value : String) -> Bool {
  if value.has_prefix("-") {
    all_digits(value[1:].to_owned())
  } else {
    all_digits(value)
  }
}

///|
fn valid_value(kind : String, name : String, value : String) -> Bool {
  match kind {
    "Boolean" => value == "Y" || value == "y" || value == "N" || value == "n"
    "Number" => parse_decimal(value) is Some(_)
    "Integer" => valid_integer(value)
    "PositiveInteger" => all_digits(value) && normalize_whole(value) != "0"
    "Date" => valid_date(value)
    "Time" => valid_time(value)
    "String" => valid_text(value, false, false)
    "IntlString" => valid_text(value, true, false)
    "MultilineString" => valid_text(value, false, true)
    "IntlMultilineString" => valid_text(value, true, true)
    "Enumeration" => !value.is_empty() && valid_text(value, false, false)
    "GridSquare" => valid_square(value)
    "GridSquareExt" => valid_square_extension(value)
    "GridSquareList" => valid_list(value, ",", valid_square)
    "Location" => valid_location(value, name)
    "IOTARefNo" => valid_iota(value)
    "POTARef" => valid_pota(value)
    "POTARefList" => valid_list(value, ",", valid_pota)
    "SOTARef" => valid_sota(value)
    "WWFFRef" => valid_wwff(value)
    "AwardList"
    | "CreditList,AwardList"
    | "CreditList"
    | "SponsoredAwardList"
    | "SecondarySubdivisionList"
    | "SecondaryAdministrativeSubdivisionListAlt" =>
      !value.is_empty() && valid_text(value, false, false)
    _ => false
  }
}
