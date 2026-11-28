///|
priv enum UserConstraint {
  Unconstrained
  OneOf(Set[String])
  InRange(String, String)
}

///|
priv struct UserDefinition {
  code : String
  kind : String
  constraint : UserConstraint
}

///|
fn parse_user_constraint(value : String, code : String) -> UserConstraint? {
  if !value.has_prefix("{") || !value.has_suffix("}") || value.length() < 3 {
    return None
  }
  let content = value[1:value.length() - 1].to_owned()
  if code == "N" {
    guard content.split_once(":") is Some((min_view, max_view)) else {
      return None
    }
    let minimum = min_view.to_owned()
    let maximum = max_view.to_owned()
    if (parse_decimal(minimum), parse_decimal(maximum))
      is (Some(lower), Some(upper)) &&
      compare_decimal(lower, upper) < 0 {
      return Some(InRange(minimum, maximum))
    }
    return None
  }
  if code == "E" {
    let values : Set[String] = Set([])
    for item in content.split(",") {
      let item = item.to_owned()
      if item.is_empty() ||
        !valid_text(item, false, false) ||
        item.contains("{") ||
        item.contains("}") ||
        values.contains(@model.canonical_name(item)) {
        return None
      }
      values.add(@model.canonical_name(item))
    }
    return Some(OneOf(values))
  }
  None
}

///|
fn Evaluation::check_definition(
  self : Evaluation,
  field : @model.Field,
) -> Unit {
  guard field.type_code.map(@model.canonical_name) is Some(code) &&
    type_codes.get(code) is Some(kind) else {
    self.add_issue(
      None,
      field,
      InvalidDefinition,
      "USERDEF must declare a known data type indicator",
    )
    return
  }
  let (name, constraint) = match field.value.split_once(",") {
    None => (field.value, Unconstrained)
    Some((name, expression)) => {
      guard parse_user_constraint(expression.to_owned(), code)
        is Some(constraint) else {
        self.add_issue(
          None,
          field,
          InvalidDefinition,
          "USERDEF constraint does not match its declared type",
        )
        return
      }
      (name.to_owned(), constraint)
    }
  }
  let key = @model.canonical_name(name)
  if known_field(name) ||
    key.has_prefix("APP_") ||
    !@model.valid_extension_name(name) ||
    self.user_fields.contains(key) {
    self.add_issue(
      None,
      field,
      InvalidDefinition,
      "USERDEF name is invalid, reserved or already declared",
    )
    return
  }
  self.user_fields[key] = { code, kind, constraint, }
}

///|
fn Evaluation::check_user_field(
  self : Evaluation,
  record : Int32?,
  field : @model.Field,
  definition : UserDefinition,
) -> Unit {
  if field.type_code is Some(given) &&
    @model.canonical_name(given) != definition.code {
    self.add_issue(
      record,
      field,
      InvalidType,
      "Value type disagrees with its USERDEF declaration",
    )
  }
  if !valid_value(definition.kind, field.name, field.value) {
    self.add_issue(
      record,
      field,
      InvalidValue,
      "User-defined value has an invalid data type",
    )
    return
  }
  match definition.constraint {
    Unconstrained => ()
    OneOf(values) =>
      if !values.contains(@model.canonical_name(field.value)) {
        self.add_issue(
          record,
          field,
          InvalidEnumeration,
          "User-defined value is outside its declared enumeration",
        )
      }
    InRange(lower, upper) =>
      if !within_decimal(field.value, lower, upper) {
        self.add_issue(
          record,
          field,
          OutsideRange,
          "User-defined value is outside its declared range",
        )
      }
  }
}

///|
fn valid_adx_app_part(text : String) -> Bool {
  if text.is_empty() {
    return false
  }
  for c in text {
    if c < ' ' || c > '~' {
      return false
    }
  }
  true
}

///|
fn valid_app_name(name : String) -> Bool {
  if !@model.valid_extension_name(name) {
    return false
  }
  let rest = name[4:].to_owned()
  for offset, char in rest.iter2() {
    if char == '_' && offset > 0 && offset + 1 < rest.length() {
      return true
    }
  }
  false
}

///|
fn Evaluation::check_app_field(
  self : Evaluation,
  record : Int32?,
  field : @model.Field,
  name : String,
  identity : (String, String)?,
) -> Unit {
  let consistent = match identity {
    Some((program, fieldname)) =>
      valid_adx_app_part(program) &&
      valid_adx_app_part(fieldname) &&
      "APP_" + program + "_" + fieldname == name
    None => valid_app_name(name)
  }
  if !consistent {
    self.add_issue(
      record,
      field,
      InvalidDefinition,
      "Application field requires APP_programid_fieldname",
    )
    return
  }
  let code = field.type_code.map(@model.canonical_name).unwrap_or("M")
  guard type_codes.get(code) is Some(kind) else {
    self.add_issue(
      record,
      field,
      InvalidType,
      "Application field has an unknown type indicator",
    )
    return
  }
  let key = identity.unwrap_or(("", name))
  match self.app_types.get(key) {
    Some(previous) =>
      if previous != code {
        self.add_issue(
          record,
          field,
          InvalidType,
          "Application field changes its first declared type",
        )
      }
    None => self.app_types[key] = code
  }
  if !valid_value(kind, name, field.value) {
    self.add_issue(
      record,
      field,
      InvalidValue,
      "Application-defined value has an invalid data type",
    )
  }
}
