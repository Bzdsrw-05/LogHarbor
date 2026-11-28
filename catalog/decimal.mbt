///|
priv struct Decimal {
  negative : Bool
  whole : String
  fraction : String
}

///|
fn is_digit(char : Char) -> Bool {
  char >= '0' && char <= '9'
}

///|
fn is_ascii_letter(char : Char) -> Bool {
  (char >= 'A' && char <= 'Z') || (char >= 'a' && char <= 'z')
}

///|
fn is_ascii_word(char : Char) -> Bool {
  is_ascii_letter(char) || is_digit(char)
}

///|
fn all_digits(value : String) -> Bool {
  value.length() > 0 && value.iter().all(is_digit)
}

///|
fn normalize_whole(value : String) -> String {
  let result = StringBuilder()
  let mut seen_nonzero = false
  for char in value {
    if seen_nonzero || char != '0' {
      result.write_char(char)
      seen_nonzero = true
    }
  }
  if seen_nonzero {
    result.to_string()
  } else {
    "0"
  }
}

///|
fn normalize_fraction(value : String) -> String {
  let result = StringBuilder()
  let mut zeros = 0
  for char in value {
    if char == '0' {
      zeros += 1
    } else {
      while zeros > 0 {
        result.write_char('0')
        zeros -= 1
      }
      result.write_char(char)
    }
  }
  result.to_string()
}

///|
fn parse_decimal(value : String) -> Decimal? {
  let mut negative = false
  let mut have_period = false
  let whole = StringBuilder()
  let fraction = StringBuilder()
  let mut digit_count = 0
  for position, char in value.iter2() {
    if position == 0 && char == '-' {
      negative = true
    } else if char == '.' && !have_period {
      have_period = true
    } else if is_digit(char) {
      if have_period {
        fraction.write_char(char)
      } else {
        whole.write_char(char)
      }
      digit_count += 1
    } else {
      return None
    }
  }
  if digit_count == 0 {
    return None
  }
  let whole = normalize_whole(whole.to_string())
  let fraction = normalize_fraction(fraction.to_string())
  Some({
    negative: negative && (whole != "0" || fraction != ""),
    whole,
    fraction,
  })
}

///|
fn compare_decimal(left : Decimal, right : Decimal) -> Int32 {
  if left.negative != right.negative {
    return if left.negative { -1 } else { 1 }
  }
  let mut comparison = left.whole.length().compare(right.whole.length())
  if comparison == 0 {
    comparison = left.whole.compare(right.whole)
  }
  if comparison == 0 {
    // Trailing zeroes have already been removed and differing missing digits are zeroes.
    comparison = left.fraction[:].lexical_compare(right.fraction[:])
  }
  if left.negative {
    -comparison
  } else {
    comparison
  }
}

///|
fn within_decimal(value : String, minimum : String, maximum : String) -> Bool {
  match parse_decimal(value) {
    None => false
    Some(number) => {
      if parse_decimal(minimum) is Some(bound) &&
        compare_decimal(number, bound) < 0 {
        return false
      }
      if parse_decimal(maximum) is Some(bound) &&
        compare_decimal(number, bound) > 0 {
        return false
      }
      true
    }
  }
}

///|
fn userdef_ordinal(name : String) -> String? {
  if !name.has_prefix("USERDEF") {
    return None
  }
  let suffix = name[7:].to_owned()
  if all_digits(suffix) && normalize_whole(suffix) != "0" {
    Some(normalize_whole(suffix))
  } else {
    None
  }
}

///|
/// Compare valid ADIF decimal spellings without floating-point rounding.
pub fn decimal_equal(left : String, right : String) -> Bool {
  match (parse_decimal(left), parse_decimal(right)) {
    (Some(a), Some(b)) => compare_decimal(a, b) == 0
    _ => false
  }
}
