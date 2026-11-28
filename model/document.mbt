///|
/// Preserves field order, spelling and value. Lines are one-based, or 0 for
/// data synthesized by a caller.
pub(all) struct Field {
  name : String
  type_code : String?
  value : String
  line : Int32
} derive(Eq, Debug)

///|
/// Ordered header fields followed by an ordered collection of QSO records.
pub(all) struct Document {
  header : Array[Field]
  records : Array[Array[Field]]
} derive(Eq, Debug)

///|
pub fn Document::empty() -> Document {
  { header: [], records: [], }
}

///|
/// ADIF identifier matching only folds ASCII. Human-entered values are kept.
pub fn canonical_name(name : String) -> String {
  let result = StringBuilder(size_hint=name.length())
  for c in name {
    if c >= 'a' && c <= 'z' {
      result.write_char((c.to_int() - 32).unsafe_to_char())
    } else {
      result.write_char(c)
    }
  }
  result.to_string()
}

///|
pub fn find_field(fields : Array[Field], name : String) -> Field? {
  let wanted = canonical_name(name)
  for field in fields {
    if canonical_name(field.name) == wanted {
      return Some(field)
    }
  }
  None
}

///|
pub fn field_value(fields : Array[Field], name : String) -> String? {
  find_field(fields, name).map(fn(field) { field.value })
}

///|
pub fn is_xml_space(text : String) -> Bool {
  for c in text {
    if c != ' ' && c != '\t' && c != '\n' && c != '\r' {
      return false
    }
  }
  true
}

///|
pub fn valid_extension_name(
  name : String,
  allow_leading_space~ : Bool = false,
) -> Bool {
  if name.is_empty() ||
    name.has_suffix(" ") ||
    (!allow_leading_space && name.has_prefix(" ")) {
    return false
  }
  for c in name {
    if c < ' ' ||
      c > '~' ||
      c == ',' ||
      c == ':' ||
      c == '<' ||
      c == '>' ||
      c == '{' ||
      c == '}' {
      return false
    }
  }
  true
}

///|
pub fn record_equal(left : Array[Field], right : Array[Field]) -> Bool {
  if left.length() != right.length() {
    return false
  }
  for i = 0; i < left.length(); i = i + 1 {
    let a = left[i]
    let b = right[i]
    if canonical_name(a.name) != canonical_name(b.name) ||
      a.type_code.map(canonical_name) != b.type_code.map(canonical_name) ||
      a.value != b.value {
      return false
    }
  }
  true
}
