///|
/// An observation date in the proleptic Gregorian calendar.
pub(all) struct Date {
  year : Int32
  month : Int32
  day : Int32
} derive(Eq, Compare, Debug)

///|
pub extend Date with Eq::{equal, not_equal}

///|
pub extend Date with Compare::{compare, op_lt, op_le, op_ge, op_gt}

///|
pub extend Date with @debug.Debug::{to_repr}

///|
fn leap_year(year : Int32) -> Bool {
  year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
}

///|
fn days_in_month(year : Int32, month : Int32) -> Int32 {
  match month {
    1 | 3 | 5 | 7 | 8 | 10 | 12 => 31
    4 | 6 | 9 | 11 => 30
    2 => if leap_year(year) { 29 } else { 28 }
    _ => 0
  }
}

///|
fn decimal_range(text : String, start : Int32, end : Int32) -> Int32? {
  let mut digits = 0
  for index = start; index < end; index = index + 1 {
    let digit = text[index].to_int() - 48
    if digit < 0 || digit > 9 {
      return None
    }
    digits = digits * 10 + digit
  }
  Some(digits)
}

///|
pub fn Date::parse(text : String) -> Date? {
  if text.length() != 8 {
    return None
  }
  match
    (
      decimal_range(text, 0, 4),
      decimal_range(text, 4, 6),
      decimal_range(text, 6, 8),
    ) {
    (Some(year), Some(month), Some(day)) if year >= 1930 &&
      day >= 1 &&
      day <= days_in_month(year, month) => Some({ year, month, day, })
    _ => None
  }
}

///|
fn date_valid(date : Date) -> Bool {
  date.year >= 1930 &&
  date.year <= 9999 &&
  date.day >= 1 &&
  date.day <= days_in_month(date.year, date.month)
}
