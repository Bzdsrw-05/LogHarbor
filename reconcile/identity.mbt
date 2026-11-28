///|
priv struct MatchKey {
  call : String
  band : String
  mode : String
} derive(Eq, Hash)

///|
priv struct ContactTime {
  start : Int64
  has_seconds : Bool
}

///|
fn ContactTime::end(self : ContactTime) -> Int64 {
  if self.has_seconds {
    self.start
  } else {
    self.start + 59L
  }
}

///|
priv struct Identity {
  key : MatchKey
  time : ContactTime
  station : String?
  submode : String?
}

///|
priv struct UnusableIdentity {
  field : String
  reason : String
}

///|
fn source_of(
  record : Array[@model.Field],
  side : InputSide,
  index : Int32,
) -> RecordSource {
  let line = match record.get(0) {
    Some(field) => field.line
    None => 0
  }
  { side, index, line, }
}

///|
fn read_identity(
  record : Array[@model.Field],
) -> Result[Identity, UnusableIdentity] {
  let fields : Map[String, @model.Field] = Map([])
  for field in record {
    let name = @model.canonical_name(field.name)
    if fields.contains(name) {
      return Err({ field: name, reason: "field occurs more than once", })
    }
    fields[name] = field
  }
  let call = match token_field(fields, "CALL") {
    Some(value) => value
    None =>
      return Err({
        field: "CALL",
        reason: "missing or invalid contact callsign",
      })
  }
  let day = match fields.get("QSO_DATE") {
    Some(field) =>
      match date_ordinal(field.value) {
        Some(value) => value
        None =>
          return Err({
            field: "QSO_DATE",
            reason: "invalid Gregorian UTC date",
          })
      }
    None => return Err({ field: "QSO_DATE", reason: "missing UTC date", })
  }
  let time = match fields.get("TIME_ON") {
    Some(field) =>
      match start_time(day, field.value) {
        Some(value) => value
        None =>
          return Err({ field: "TIME_ON", reason: "invalid UTC start time", })
      }
    None => return Err({ field: "TIME_ON", reason: "missing UTC start time", })
  }
  let band = match read_band(fields) {
    Ok(value) => value
    Err(issue) => return Err(issue)
  }
  let mode = match token_field(fields, "MODE") {
    Some(value) => value
    None =>
      return Err({ field: "MODE", reason: "missing or invalid operating mode", })
  }
  let station_name = if fields.contains("STATION_CALLSIGN") {
    "STATION_CALLSIGN"
  } else {
    "OPERATOR"
  }
  let station = token_field(fields, station_name)
  if fields.contains(station_name) && station is None {
    return Err({
      field: station_name,
      reason: "invalid logging station callsign",
    })
  }
  let submode = token_field(fields, "SUBMODE")
  if fields.contains("SUBMODE") && submode is None {
    return Err({ field: "SUBMODE", reason: "invalid operating submode", })
  }
  Ok({ key: { call, band, mode, }, time, station, submode, })
}

///|
fn token_field(fields : Map[String, @model.Field], name : String) -> String? {
  match fields.get(name) {
    Some(field) => identity_token(field.value)
    None => None
  }
}

///|
/// Callsign modifiers such as /P are significant. Retain other printable
/// token punctuation used by ADIF modes and band designators as well.
fn identity_token(value : String) -> String? {
  if value.length() > 128 {
    return None
  }
  let token = value.trim().to_owned()
  if token.is_empty() {
    return None
  }
  for character in token.to_array() {
    if character < '!' || character > '~' {
      return None
    }
  }
  Some(token.to_upper())
}

///|
fn read_band(
  fields : Map[String, @model.Field],
) -> Result[String, UnusableIdentity] {
  let explicit = token_field(fields, "BAND")
  if fields.contains("BAND") && explicit is None {
    return Err({ field: "BAND", reason: "invalid transmit band", })
  }
  let frequency_band = match fields.get("FREQ") {
    Some(field) => @catalog.band_for_frequency(field.value.trim().to_owned())
    None => None
  }
  match (explicit, frequency_band) {
    (Some(band), Some(inferred)) if band != inferred =>
      Err({
        field: "BAND",
        reason: "transmit band and transmit frequency disagree",
      })
    (Some(band), _) | (None, Some(band)) => Ok(band)
    (None, None) =>
      Err({
        field: "BAND",
        reason: "missing transmit band and no frequency in a known band",
      })
  }
}

///|
fn read_digits(digits : Array[Char], offset : Int32, count : Int32) -> Int32? {
  let mut value = 0
  for index = offset; index < offset + count; index = index + 1 {
    let digit = digits[index]
    if digit < '0' || digit > '9' {
      return None
    }
    value = value * 10 + digit.to_int() - '0'.to_int()
  }
  Some(value)
}

///|
fn leap_year(year : Int32) -> Bool {
  year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
}

///|
fn month_length(year : Int32, month : Int32) -> Int32 {
  match month {
    2 => if leap_year(year) { 29 } else { 28 }
    4 | 6 | 9 | 11 => 30
    _ => 31
  }
}

///|
fn date_ordinal(text : String) -> Int32? {
  if text.length() != 8 {
    return None
  }
  let digits = text.to_array()
  if digits.length() != 8 {
    return None
  }
  match
    (
      read_digits(digits, 0, 4),
      read_digits(digits, 4, 2),
      read_digits(digits, 6, 2),
    ) {
    (Some(year), Some(month), Some(day)) if year >= 1930 &&
      month >= 1 &&
      month <= 12 =>
      if day <= 0 || day > month_length(year, month) {
        None
      } else {
        let previous_years = year - 1
        let mut ordinal = previous_years * 365 +
          previous_years / 4 -
          previous_years / 100 +
          previous_years / 400 +
          day -
          1
        for preceding = 1; preceding < month; preceding = preceding + 1 {
          ordinal = ordinal + month_length(year, preceding)
        }
        Some(ordinal)
      }
    _ => None
  }
}

///|
fn start_time(day : Int32, text : String) -> ContactTime? {
  let width = text.length()
  if width != 4 && width != 6 {
    return None
  }
  let digits = text.to_array()
  if digits.length() != width {
    return None
  }
  let seconds = if width == 6 { read_digits(digits, 4, 2) } else { Some(0) }
  match (read_digits(digits, 0, 2), read_digits(digits, 2, 2), seconds) {
    (Some(hour), Some(minute), Some(second)) if hour < 24 &&
      minute < 60 &&
      second < 60 =>
      Some({
        start: day.to_int64() * 86400L +
        (hour * 3600 + minute * 60 + second).to_int64(),
        has_seconds: width == 6,
      })
    _ => None
  }
}
