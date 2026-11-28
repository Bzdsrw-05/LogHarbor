///|
priv struct Encoder {
  out : StringBuilder
  users : Set[String]
  application_names : Map[(Int32, Int32), ApplicationName]
}

///|
fn escape_xml(
  out : StringBuilder,
  text : String,
  attr : Bool,
  line : Int32,
) -> Unit raise AdxError {
  for c in text {
    if !legal_xml_char(c) {
      fail(line, "value contains a character forbidden in XML 1.0")
    }
    match c {
      '&' => out.write_string("&amp;")
      '<' => out.write_string("&lt;")
      '>' => out.write_string("&gt;")
      '"' if attr => out.write_string("&quot;")
      '\r' => out.write_string("&#xD;")
      '\n' if attr => out.write_string("&#xA;")
      '\t' if attr => out.write_string("&#x9;")
      _ => out.write_char(c)
    }
  }
}

///|
fn Encoder::element(
  self : Encoder,
  tag : String,
  attributes : Array[(String, String)],
  value : String,
  line : Int32,
  indent : String,
) -> Unit raise AdxError {
  self.out.write_string(indent)
  self.out.write_char('<')
  self.out.write_string(tag)
  for attr in attributes {
    self.out.write_char(' ')
    self.out.write_string(attr.0)
    self.out.write_string("=\"")
    escape_xml(self.out, attr.1, true, line)
    self.out.write_char('"')
  }
  self.out.write_char('>')
  escape_xml(self.out, value, false, line)
  self.out.write_string("</" + tag + ">\n")
}

///|
fn enc_type(
  field : @model.Field,
  default_type : String,
) -> String raise AdxError {
  let kind = field.type_code.map(@model.canonical_name).unwrap_or(default_type)
  if !valid_app_type(kind) {
    fail(field.line, "invalid ADIF extension data type")
  }
  kind
}

///|
fn check_plain_field(
  field : @model.Field,
  name : String,
) -> Unit raise AdxError {
  if !valid_simple_tag(name) ||
    name == "ADX" ||
    name == "HEADER" ||
    name == "RECORDS" ||
    name == "RECORD" ||
    name == "APP" ||
    name == "USERDEF" {
    fail(field.line, "field does not have an ADX element name: " + name)
  }
}

///|
fn Encoder::header_field(
  self : Encoder,
  field : @model.Field,
) -> Unit raise AdxError {
  let name = @model.canonical_name(field.name)
  if !name.has_prefix("USERDEF") {
    check_plain_field(field, name)
    self.element(name, [], field.value, field.line, "    ")
    return
  }
  let id = match positive_id(name[7:].to_owned()) {
    Some(value) => value
    None =>
      raise InvalidAdx(
        field.line,
        1,
        "invalid user field definition identifier",
      )
  }
  let (definition, constraint) = definition_name(field)
  let user = @model.canonical_name(definition)
  if !@model.valid_extension_name(user) || self.users.contains(user) {
    fail(field.line, "invalid or repeated user-defined field name " + user)
  }
  self.users.add(user)
  // ADI may omit a type for unrestricted fields. A constraint is sufficient
  // to infer the type in this one conversion case.
  let default_type = match constraint {
    None => "M"
    Some(c) => if c.contains(":") { "N" } else { "E" }
  }
  let kind = enc_type(field, default_type)
  let attrs = [("FIELDID", id), ("TYPE", kind)]
  if constraint is Some(c) {
    if !c.has_prefix("{") || !c.has_suffix("}") {
      fail(field.line, "invalid USERDEF constraint")
    }
    attrs.push(
      (if kind != "E" && c.contains(":") { "RANGE" } else { "ENUM" }, c),
    )
  }
  self.element("USERDEF", attrs, user, field.line, "    ")
}

///|
fn Encoder::record_field(
  self : Encoder,
  field : @model.Field,
  record : Int32,
  offset : Int32,
) -> Unit raise AdxError {
  let name = @model.canonical_name(field.name)
  let indent = "      "
  if name.has_prefix("APP_") {
    let (program, item) = match self.application_names.get((record, offset)) {
      Some(entry) => {
        check_app_parts(entry.program, entry.name, field.line)
        if name != join_app_name(entry.program, entry.name) {
          fail(field.line, "application name mapping does not match field")
        }
        self.application_names.remove((record, offset))
        (entry.program, entry.name)
      }
      None => plain_app_name(name, field.line)
    }
    let attrs = [("PROGRAMID", program), ("FIELDNAME", item)]
    if field.type_code is Some(_) {
      attrs.push(("TYPE", enc_type(field, "M")))
    }
    self.element("APP", attrs, field.value, field.line, indent)
  } else if self.users.contains(name) {
    self.element(
      "USERDEF",
      [("FIELDNAME", name)],
      field.value,
      field.line,
      indent,
    )
  } else {
    check_plain_field(field, name)
    self.element(name, [], field.value, field.line, indent)
  }
}

///|
/// Serialize ADX with the supplied position-specific application identity map.
pub fn write_file(file : AdxFile) -> String raise AdxError {
  let self : Encoder = {
    out: StringBuilder(),
    users: Set([]),
    application_names: Map([]),
  }
  for item in file.application_names {
    let key = (item.record, item.field)
    if self.application_names.contains(key) {
      fail(1, "duplicate application name mapping")
    }
    self.application_names[key] = item
  }
  self.out.write_string(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<ADX>\n  <HEADER>\n",
  )
  for field in file.document.header {
    self.header_field(field)
  }
  self.out.write_string("  </HEADER>\n  <RECORDS>\n")
  for record_number, record in file.document.records {
    self.out.write_string("    <RECORD>\n")
    for offset, field in record {
      self.record_field(field, record_number, offset)
    }
    self.out.write_string("    </RECORD>\n")
  }
  if !self.application_names.is_empty() {
    fail(1, "unused application name mapping")
  }
  self.out.write_string("  </RECORDS>\n</ADX>\n")
  self.out.to_string()
}

///|
/// Serialize ADI-compatible fields to ADX. Supply a map for ambiguous APP names.
pub fn write(
  document : @model.Document,
  application_names~ : Array[ApplicationName] = [],
) -> String raise AdxError {
  write_file({ document, application_names, })
}
