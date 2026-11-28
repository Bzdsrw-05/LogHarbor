///|
/// ADI writes a single joined application name. ADX stores two attributes.
/// Retain the separate names and their location for exact ADX round trips.
pub(all) struct ApplicationName {
  record : Int32
  field : Int32
  program : String
  name : String
} derive(Eq, Debug)

///|
pub(all) struct AdxFile {
  document : @model.Document
  application_names : Array[ApplicationName]
} derive(Debug)

///|
pub(all) struct Limits {
  max_units : Int32
  max_records : Int32
  max_fields : Int32
  max_field_units : Int32
} derive(Debug)

///|
pub fn default_limits() -> Limits {
  {
    max_units: 32 * 1024 * 1024,
    max_records: 1_000_000,
    max_fields: 1024,
    max_field_units: 1_000_000,
  }
}

///|
pub suberror AdxError {
  InvalidAdx(Int32, Int32, String)
} derive(Debug)

///|
fn fail(line : Int32, message : String) -> Unit raise AdxError {
  raise InvalidAdx(line, 1, message)
}

///|
fn name_part(name : String) -> String {
  match name.split_once(":") {
    Some((_, part)) => part.to_owned()
    None => name
  }
}

///|
fn valid_simple_tag(name : String) -> Bool {
  if name.is_empty() {
    return false
  }
  let mut first = true
  for c in name {
    if !((c >= 'A' && c <= 'Z') || c == '_' || (!first && c >= '0' && c <= '9')) {
      return false
    }
    first = false
  }
  true
}

///|
fn valid_app_type(kind : String) -> Bool {
  match @model.canonical_name(kind) {
    "B" | "D" | "E" | "G" | "I" | "L" | "M" | "N" | "P" | "S" | "T" => true
    _ => false
  }
}

///|
fn positive_id(text : String) -> String? {
  let result = StringBuilder()
  let mut started = false
  for c in text {
    if c < '0' || c > '9' {
      return None
    }
    if started || c != '0' {
      started = true
      result.write_char(c)
    }
  }
  if started {
    Some(result.to_string())
  } else {
    None
  }
}

///|
fn definition_name(field : @model.Field) -> (String, String?) {
  match field.value.split_once(",") {
    Some((name, constraint)) => (name.to_owned(), Some(constraint.to_owned()))
    None => (field.value, None)
  }
}

///|
fn legal_xml_char(c : Char) -> Bool {
  let n = c.to_int()
  n == 9 ||
  n == 10 ||
  n == 13 ||
  (n >= 0x20 && n <= 0xD7FF) ||
  (n >= 0xE000 && n <= 0xFFFD) ||
  (n >= 0x10000 && n <= 0x10FFFF)
}

///|
fn join_app_name(program : String, name : String) -> String {
  "APP_" + @model.canonical_name(program) + "_" + @model.canonical_name(name)
}

///|
fn check_app_parts(
  program : String,
  field : String,
  line : Int32,
) -> Unit raise AdxError {
  if !@model.valid_extension_name(program, allow_leading_space=true) ||
    !@model.valid_extension_name(field, allow_leading_space=true) ||
    !@model.valid_extension_name(
      join_app_name(program, field),
      allow_leading_space=true,
    ) {
    fail(line, "invalid application field identity")
  }
}

///|
fn plain_app_name(
  flat : String,
  line : Int32,
) -> (String, String) raise AdxError {
  let raw = flat[4:].to_owned()
  match raw.split_once("_") {
    Some((program, name)) => {
      let a = program.to_owned()
      let b = name.to_owned()
      if b.contains("_") {
        fail(
          line, "ambiguous ADI application name; supply an explicit PROGRAMID and FIELDNAME mapping",
        )
      }
      check_app_parts(a, b, line)
      (a, b)
    }
    None => raise InvalidAdx(line, 1, "missing application field name")
  }
}
