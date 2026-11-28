///|
fn check_field_value(field : @model.Field) -> Unit raise CodecError {
  let location = model_position(field)
  let multiline = permits_multiline(field.type_code)
  let mut pending_lf = false
  for char in field.value {
    pending_lf = value_char(char, pending_lf, multiline, location)
  }
  if pending_lf {
    raise Problem(InvalidValue, location, "ADI line breaks must be CRLF")
  }
}

///|
fn append_field(
  output : StringBuilder,
  field : @model.Field,
  names : Map[String, Unit],
  in_header : Bool,
) -> Unit raise CodecError {
  let p = model_position(field)
  let name = field.name.to_upper()
  if !name_is_valid(field.name) {
    raise Problem(InvalidName, p, "The field name cannot be represented in ADI")
  }
  check_standard_field(name, p)
  if names.contains(name) {
    raise Problem(
      DuplicateField,
      p,
      "The field \{name} occurs twice in the same section",
    )
  }
  let indicator = match field.type_code {
    Some(raw) if indicator_allowed(name, raw, in_header) => ":" + raw.to_upper()
    Some(_) =>
      raise Problem(
        InvalidType,
        p,
        "The field type indicator cannot be represented in ADI",
      )
    None => ""
  }
  check_field_value(field)
  names[name] = ()
  output.write_string("<")
  output.write_string(name)
  output.write_string(":")
  output.write_string(field.value.length().to_string())
  output.write_string(indicator)
  output.write_string(">")
  output.write_string(field.value)
  output.write_string("\r\n")
}

///|
fn write_section(
  fields : Array[@model.Field],
  prefix : String,
  suffix : String,
  in_header : Bool,
) -> String raise CodecError {
  let output = StringBuilder()
  let names = Map([])
  output.write_string(prefix)
  for field in fields {
    append_field(output, field, names, in_header)
  }
  output.write_string(suffix)
  output.to_string()
}

///|
/// Produces a complete header block, including the opening prose required by
/// §IV.A.3. An empty header can be omitted by callers.
pub fn write_header(header : Array[@model.Field]) -> String raise CodecError {
  write_section(header, "ADIF export\r\n", "<EOH>\r\n", true)
}

///|
/// Produces one complete record; concatenate these chunks after the optional
/// header to export without retaining the entire document.
pub fn write_record(record : Array[@model.Field]) -> String raise CodecError {
  if record.is_empty() {
    raise Problem(
      MissingRecord,
      start_position(),
      "An ADI record requires at least one field",
    )
  }
  write_section(record, "", "<EOR>\r\n", false)
}

///|
pub fn write(document : @model.Document) -> String raise CodecError {
  if document.records.is_empty() {
    raise Problem(
      MissingRecord,
      start_position(),
      "ADI requires at least one record",
    )
  }
  let output = StringBuilder()
  if !document.header.is_empty() {
    output.write_string(write_header(document.header))
  }
  let intl_names = dormant_intl_names(document.header)
  for record in document.records {
    for field in record {
      if intl_names.contains(@model.canonical_name(field.name)) {
        raise Problem(
          InvalidType,
          model_position(field),
          "A dormant international USERDEF declaration cannot be used in an ADI record",
        )
      }
    }
    output.write_string(write_record(record))
  }
  output.to_string()
}
