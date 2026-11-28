///|
priv enum Scope {
  BeforeRoot
  RootBeforeHeader
  Header
  RootBeforeRecords
  Records
  Record
  RootAfterRecords
  Done
} derive(Eq)

///|
priv struct ActiveField {
  element : String
  name : String?
  kind : String?
  constraint : String?
  app : (String, String)?
  line : Int32
  nil : Bool
  data : StringBuilder
  mut length : Int32
}

///|
priv struct Decoder {
  limits : Limits
  header : Array[@model.Field]
  records : Array[Array[@model.Field]]
  applications : Array[ApplicationName]
  mut scope : Scope
  mut field_count : Int32
  mut record : Array[@model.Field]
  mut field : ActiveField?
}

///|
fn parse_attributes(
  element : @xml.NamespaceElement,
  line : Int32,
) -> (Map[String, String], Bool?) raise AdxError {
  let result : Map[String, String] = Map([])
  let mut nil : Bool? = None
  for attr in element.attributes {
    let key = attr.name.local_name
    if key == "nil" && attr.name.namespace_uri == Some(schema_instance_uri) {
      nil = Some(nil_value(attr.value, line))
      continue
    }
    if result.contains(key) {
      fail(line, "duplicate local XML attribute name " + key)
    }
    result[key] = attr.value
  }
  (result, nil)
}

///|
fn allow_attrs(
  attrs : Map[String, String],
  allowed : Array[String],
  line : Int32,
) -> Unit raise AdxError {
  for key, _ in attrs {
    if !allowed.contains(key) {
      fail(line, "unexpected ADX attribute " + key)
    }
  }
}

///|
fn required(
  attrs : Map[String, String],
  key : String,
  line : Int32,
) -> String raise AdxError {
  match attrs.get(key) {
    Some(value) if !value.is_empty() => value
    _ => raise InvalidAdx(line, 1, "missing required attribute " + key)
  }
}

///|
fn new_field(
  tag : String,
  attrs : Map[String, String],
  in_header : Bool,
  nil : Bool,
  line : Int32,
) -> ActiveField raise AdxError {
  let (name, kind, constraint, app) : (
    String?,
    String?,
    String?,
    (String, String)?,
  ) = match tag {
    "USERDEF" if in_header => {
      allow_attrs(attrs, ["FIELDID", "TYPE", "ENUM", "RANGE"], line)
      let raw_id = required(attrs, "FIELDID", line)
      let id = match positive_id(raw_id) {
        Some(id) => id
        None => raise InvalidAdx(line, 1, "invalid USERDEF FIELDID")
      }
      let field_type = required(attrs, "TYPE", line)
      if !valid_app_type(field_type) {
        fail(line, "invalid USERDEF TYPE")
      }
      let constraint = match (attrs.get("ENUM"), attrs.get("RANGE")) {
        (Some(_), Some(_)) =>
          raise InvalidAdx(line, 1, "USERDEF requires at most one constraint")
        (Some(values), None) => {
          if !values.has_prefix("{") || !values.has_suffix("}") {
            fail(line, "invalid USERDEF ENUM delimiter")
          }
          Some(values)
        }
        (None, Some(bounds)) => {
          if !bounds.has_prefix("{") ||
            !bounds.has_suffix("}") ||
            !bounds.contains(":") {
            fail(line, "invalid USERDEF RANGE delimiter")
          }
          Some(bounds)
        }
        _ => None
      }
      (
        Some("USERDEF" + id),
        Some(@model.canonical_name(field_type)),
        constraint,
        None,
      )
    }
    "USERDEF" => {
      allow_attrs(attrs, ["FIELDNAME", "TYPE"], line)
      let field_name = required(attrs, "FIELDNAME", line)
      if !@model.valid_extension_name(field_name) {
        fail(line, "invalid USERDEF FIELDNAME")
      }
      (Some(@model.canonical_name(field_name)), None, None, None)
    }
    "APP" if !in_header => {
      allow_attrs(attrs, ["PROGRAMID", "FIELDNAME", "TYPE"], line)
      let program = required(attrs, "PROGRAMID", line)
      let field_name = required(attrs, "FIELDNAME", line)
      check_app_parts(program, field_name, line)
      let field_type = attrs.get("TYPE").map(@model.canonical_name)
      if field_type is Some(kind) && !valid_app_type(kind) {
        fail(line, "invalid APP TYPE")
      }
      (
        Some(join_app_name(program, field_name)),
        field_type,
        None,
        Some((program, field_name)),
      )
    }
    "APP" => raise InvalidAdx(line, 1, "APP is only allowed in a record")
    _ => {
      allow_attrs(attrs, [], line)
      if !valid_simple_tag(tag) ||
        tag == "ADX" ||
        tag == "HEADER" ||
        tag == "RECORDS" ||
        tag == "RECORD" {
        fail(line, "invalid ADIF element " + tag)
      }
      (Some(tag), None, None, None)
    }
  }
  {
    element: tag,
    name,
    kind,
    constraint,
    app,
    line,
    nil,
    data: StringBuilder(),
    length: 0,
  }
}

///|
fn Decoder::start(
  self : Decoder,
  element : @xml.NamespaceElement,
  line : Int32,
) -> Unit raise AdxError {
  if self.field is Some(_) {
    fail(line, "nested markup in an ADIF field")
  }
  let name = element.name.local_name
  let (attrs, nil) = parse_attributes(element, line)
  if nil is Some(_) &&
    (self.scope != Record || !nillable_record_fields.contains(name)) {
    fail(line, "XML Schema nil is not allowed on this ADX element")
  }
  match (self.scope, name) {
    (BeforeRoot, "ADX") => {
      allow_attrs(attrs, [], line)
      self.scope = RootBeforeHeader
    }
    (RootBeforeHeader, "HEADER") => {
      allow_attrs(attrs, [], line)
      self.scope = Header
      self.field_count = 0
    }
    (RootBeforeRecords, "RECORDS") => {
      allow_attrs(attrs, [], line)
      self.scope = Records
    }
    (Records, "RECORD") => {
      allow_attrs(attrs, [], line)
      if self.records.length() >= self.limits.max_records {
        fail(line, "ADX record limit exceeded")
      }
      self.scope = Record
      self.record = []
      self.field_count = 0
    }
    (Header, _) | (Record, _) => {
      let in_header = self.scope == Header
      if self.field_count >= self.limits.max_fields {
        fail(line, "ADX field count limit exceeded")
      }
      self.field_count += 1
      self.field = Some(
        new_field(name, attrs, in_header, nil.unwrap_or(false), line),
      )
    }
    _ => fail(line, "unexpected ADX element " + name)
  }
}

///|
fn Decoder::end(
  self : Decoder,
  name : String,
  line : Int32,
) -> Unit raise AdxError {
  match self.field {
    Some(active) => {
      if name != active.element {
        fail(line, "mismatched ADIF field close")
      }
      self.field = None
      if active.nil {
        return
      }
      let data = active.data.to_string()
      let item_name = active.name.unwrap_or("")
      let value = if self.scope == Header && name == "USERDEF" {
        if !@model.valid_extension_name(data) {
          fail(active.line, "invalid USERDEF name")
        }
        @model.canonical_name(data) +
        active.constraint.map(fn(constraint) { "," + constraint }).unwrap_or("")
      } else {
        data
      }
      let field : @model.Field = {
        name: item_name,
        type_code: active.kind,
        value,
        line: active.line,
      }
      if self.scope == Header {
        self.header.push(field)
      } else {
        if active.app is Some((program, name)) {
          self.applications.push({
            record: self.records.length(),
            field: self.record.length(),
            program,
            name,
          })
        }
        self.record.push(field)
      }
    }
    None =>
      match (self.scope, name) {
        (Header, "HEADER") => self.scope = RootBeforeRecords
        (Record, "RECORD") => {
          self.records.push(self.record)
          self.scope = Records
        }
        (Records, "RECORDS") => self.scope = RootAfterRecords
        (RootAfterRecords, "ADX") => self.scope = Done
        _ => fail(line, "unexpected ADX end element " + name)
      }
  }
}

///|
fn Decoder::characters(
  self : Decoder,
  data : String,
  line : Int32,
) -> Unit raise AdxError {
  match self.field {
    Some(active) => {
      if active.nil && !data.is_empty() {
        fail(line, "a nil ADX field must not contain character data")
      }
      if data.length() > self.limits.max_field_units - active.length {
        fail(line, "ADX field size limit exceeded")
      }
      for c in data {
        if !legal_xml_char(c) {
          fail(line, "invalid XML character")
        }
      }
      active.data.write_string(data)
      active.length += data.length()
    }
    None =>
      if !@model.is_xml_space(data) {
        fail(line, "text is only allowed inside an ADIF field")
      }
  }
}

///|
/// Reject document type declarations before the XML reader can interpret any
/// internal subset, while ignoring the same text in comments and instructions.
fn reject_dtd(input : String) -> Unit raise AdxError {
  let mut index = 0
  while index < input.length() {
    let rest = input[index:]
    let skip = match rest.find("<") {
      Some(found) => found
      None => break
    }
    let start = index + skip
    let markup = input[start:]
    let terminator = if markup.has_prefix("<!--") {
      Some("-->")
    } else if markup.has_prefix("<?") {
      Some("?>")
    } else if markup.has_prefix("<![CDATA[") {
      Some("]]>")
    } else {
      if markup.has_prefix("<!DOCTYPE") {
        fail(1, "ADX forbids XML document type declarations")
      }
      None
    }
    index = match terminator {
      Some(end) =>
        match markup.find(end) {
          Some(offset) => start + offset + end.length()
          None => input.length()
        }
      None => start + 1
    }
  }
}

///|
/// Parse ADX while preserving both components of each application field name.
pub fn parse_file(
  text : String,
  limits~ : Limits = default_limits(),
) -> AdxFile raise AdxError {
  if limits.max_units < 0 ||
    limits.max_records < 0 ||
    limits.max_fields < 0 ||
    limits.max_field_units < 0 ||
    text.length() > limits.max_units {
    fail(1, "invalid limits or ADX input size limit exceeded")
  }
  let input = if text.has_prefix("\u{FEFF}") {
    text[1:].to_owned()
  } else {
    text
  }
  reject_dtd(input)
  let self : Decoder = {
    limits,
    header: [],
    records: [],
    applications: [],
    scope: BeforeRoot,
    field_count: 0,
    record: [],
    field: None,
  }
  let reader = @xml.NamespaceReader::from_string(input)
  while true {
    let event = reader.read_event() catch {
      @xml.At(error~, span~) =>
        raise InvalidAdx(span.start.line, span.start.column, error.to_string())
    }
    let line = event.span.start.line
    match event.kind {
      @xml.Start(element) => self.start(element, line)
      @xml.Empty(element) => {
        self.start(element, line)
        self.end(element.name.local_name, line)
      }
      @xml.End(name) => self.end(name.local_name, line)
      @xml.Text(data) => self.characters(data, line)
      @xml.Comment(_) | @xml.PI(..) => ()
      @xml.CData(data) => {
        if self.field is Some(_) {
          fail(line, "ADX fields forbid CDATA sections")
        }
        self.characters(data, line)
      }
      @xml.DocType(_) =>
        fail(line, "ADX forbids XML document type declarations")
      @xml.Decl(version~, encoding~, ..) =>
        if version != "1.0" ||
          encoding.map(@model.canonical_name).unwrap_or("UTF-8") != "UTF-8" {
          fail(line, "ADX requires XML 1.0 with UTF-8")
        }
      @xml.Eof => break
    }
  }
  if self.scope != Done {
    fail(reader.line(), "ADX requires HEADER followed by RECORDS")
  }
  {
    document: { header: self.header, records: self.records, },
    application_names: self.applications,
  }
}

///|
/// Convenience view for consumers that do not re-encode ADX application names.
pub fn parse(
  text : String,
  limits~ : Limits = default_limits(),
) -> @model.Document raise AdxError {
  parse_file(text, limits~).document
}
