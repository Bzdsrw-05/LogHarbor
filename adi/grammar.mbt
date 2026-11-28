///|
priv enum Tag {
  HeaderEnd
  RecordEnd
  IgnoredText
  Data(String, Int32, String?)
}

///|
fn ascii_printable(byte : Byte) -> Bool {
  byte >= b' ' && byte <= b'~'
}

///|
fn decode_ascii(data : Array[Byte]) -> String {
  let result = StringBuilder(size_hint=data.length())
  for byte in data {
    result.write_char(byte.to_char())
  }
  result.to_string()
}

///|
fn name_is_valid(name : String) -> Bool {
  @model.valid_extension_name(name)
}

///|
fn check_standard_field(
  name : String,
  position : Position,
) -> Unit raise CodecError {
  if @catalog.adx_only_field(name) {
    raise Problem(
      InvalidType,
      position,
      "Standard international field \{name} requires ADX",
    )
  }
}

///|
fn type_is_adi(code : String) -> Bool {
  match code.to_upper() {
    "B" | "D" | "E" | "L" | "M" | "N" | "S" | "T" => true
    _ => false
  }
}

///|
fn intl_type(code : String) -> Bool {
  match code.to_upper() {
    "I" | "G" => true
    _ => false
  }
}

///|
fn userdef_name(name : String) -> Bool {
  let canonical = @model.canonical_name(name)
  guard canonical.strip_prefix("USERDEF") is Some(suffix) else { return false }
  let mut positive = false
  for digit in suffix {
    if digit < '0' || digit > '9' {
      return false
    }
    if digit != '0' {
      positive = true
    }
  }
  positive
}

///|
// The official 3.1.8 ADI sample includes I/G on USERDEFn header declarations.
// The declaration is ASCII text. It cannot authorize I/G QSO data in ADI.
fn indicator_allowed(name : String, code : String, in_header : Bool) -> Bool {
  type_is_adi(code) || (in_header && intl_type(code) && userdef_name(name))
}

///|
fn dormant_intl_names(header : Array[@model.Field]) -> Set[String] {
  let names = Set([])
  for field in header {
    if userdef_name(field.name) &&
      field.type_code is Some(code) &&
      intl_type(code) {
      let name = match field.value.split_once(",") {
        Some((name, _)) => name.to_owned()
        None => field.value
      }
      names.add(@model.canonical_name(name))
    }
  }
  names
}

///|
fn permits_multiline(field_type : String?) -> Bool {
  match field_type {
    Some(code) => code.to_upper() == "M"
    None => true
  }
}

///|
fn value_char(
  char : Char,
  pending_lf : Bool,
  multiline : Bool,
  position : Position,
) -> Bool raise CodecError {
  if pending_lf {
    if char != '\n' {
      raise Problem(InvalidValue, position, "ADI line breaks must be CRLF")
    }
    return false
  }
  if char == '\r' && multiline {
    return true
  }
  if char < ' ' || char > '~' {
    raise Problem(
      InvalidValue,
      position,
      "This field value cannot be represented in ADI",
    )
  }
  false
}

///|
fn parse_size(
  raw : String,
  limit : Int32,
  position : Position,
) -> Int32 raise CodecError {
  if raw.is_empty() {
    raise Problem(InvalidLength, position, "The field length is empty")
  }
  let mut result = 0
  for char in raw {
    if char < '0' || char > '9' {
      raise Problem(
        InvalidLength,
        position,
        "The field length requires decimal digits",
      )
    }
    let digit = char.to_int() - 48
    if result > limit / 10 || (result == limit / 10 && digit > limit % 10) {
      raise Problem(
        LimitExceeded,
        position,
        "The declared field length exceeds the configured limit",
      )
    }
    result = result * 10 + digit
  }
  result
}

///|
fn parse_tag(
  data : Array[Byte],
  position : Position,
  limits : Limits,
  in_header : Bool,
) -> Tag raise CodecError {
  let raw = decode_ascii(data)
  match raw.to_upper() {
    "EOH" => return HeaderEnd
    "EOR" => return RecordEnd
    _ => ()
  }
  let pieces = raw.split(":").map(piece => piece.to_owned()).collect()
  if pieces.length() == 1 {
    return IgnoredText
  }
  if pieces.length() > 3 {
    raise Problem(
      InvalidTag,
      position,
      "Expected a data specifier or record marker",
    )
  }
  let name = pieces[0]
  if !name_is_valid(name) {
    raise Problem(
      InvalidName,
      position,
      "The data specifier contains an invalid field name",
    )
  }
  let size = parse_size(pieces[1], limits.max_field_bytes, position)
  let value_type = if pieces.length() == 3 {
    let code = pieces[2].to_upper()
    if !indicator_allowed(name, code, in_header) {
      raise Problem(
        InvalidType,
        position,
        "The field type indicator is not allowed in ADI",
      )
    }
    Some(code)
  } else {
    None
  }
  Data(name.to_upper(), size, value_type)
}
