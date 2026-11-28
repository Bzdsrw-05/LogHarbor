///|
priv struct FieldPolicy {
  allow : Set[String]?
  drop : Set[String]
  remove_unused_definitions : Bool
}

///|
fn portable_field_name(name : String) -> Bool {
  @model.valid_extension_name(name, allow_leading_space=true)
}

///|
fn field_names(
  names : Array[String],
  applications : ApplicationIndex,
) -> Result[Set[String], CurateError] {
  let fields = Set([])
  for name in names {
    let canonical = @model.canonical_name(name)
    if applications.ambiguous.contains(canonical) {
      return Err(AmbiguousApplicationName(canonical))
    }
    if !portable_field_name(name) && !applications.by_name.contains(canonical) {
      return Err(InvalidFieldName(name))
    }
    fields.add(canonical)
  }
  Ok(fields)
}

///|
fn FieldPolicy::prepare(
  redaction : Redaction,
  applications : ApplicationIndex,
) -> Result[FieldPolicy, CurateError] {
  let allow = match redaction.allow_fields {
    None => None
    Some(names) =>
      match field_names(names, applications) {
        Ok(fields) => Some(fields)
        Err(error) => return Err(error)
      }
  }
  let drop = match field_names(redaction.drop_fields, applications) {
    Ok(fields) => fields
    Err(error) => return Err(error)
  }
  Ok({
    allow,
    drop,
    remove_unused_definitions: redaction.drop_unused_definitions ||
    allow is Some(_),
  })
}

///|
fn FieldPolicy::keeps(self : FieldPolicy, name : String) -> Bool {
  if self.drop.contains(name) {
    return false
  }
  match self.allow {
    None => true
    Some(names) => names.contains(name)
  }
}

///|
fn userdef_id(name : String) -> String? {
  if !name.has_prefix("USERDEF") || name.length() == 7 {
    return None
  }
  let digits = name[7:].to_owned()
  let mut nonzero = false
  for c in digits {
    if c < '0' || c > '9' {
      return None
    }
    nonzero = nonzero || c != '0'
  }
  if !nonzero {
    return None
  }
  let mut index = 0
  while digits[index] == '0' {
    index += 1
  }
  Some(digits[index:].to_owned())
}

///|
fn declared_name(definition : @model.Field) -> String {
  let name = match definition.value.split_once(",") {
    Some((first, _)) => first.to_owned()
    None => definition.value
  }
  @model.canonical_name(name)
}

///|
fn tally(counts : Map[String, Int32], name : String) -> Unit {
  counts[name] = counts.get(name).unwrap_or(0) + 1
}

///|
fn preserve_header(
  fields : Array[@model.Field],
  policy : FieldPolicy,
  active : Set[String],
  removed : Map[String, Int32],
) -> Result[Array[@model.Field], CurateError] {
  let header = []
  let ids : Set[String] = Set([])
  let user_names : Set[String] = Set([])
  for field in fields {
    let name = @model.canonical_name(field.name)
    if userdef_id(name) is Some(id) {
      let user_name = declared_name(field)
      if !@model.valid_extension_name(user_name) ||
        @catalog.known_field(user_name) ||
        ids.contains(id) ||
        user_names.contains(user_name) {
        return Err(InvalidDefinition(name, field.line))
      }
      ids.add(id)
      user_names.add(user_name)
      if active.contains(user_name) {
        if policy.drop.contains(name) {
          return Err(DefinitionDependency(user_name, name))
        }
        header.push(field)
      } else if policy.remove_unused_definitions || !policy.keeps(name) {
        tally(removed, name)
      } else {
        header.push(field)
      }
    } else if policy.keeps(name) {
      header.push(field)
    } else {
      tally(removed, name)
    }
  }
  Ok(header)
}

///|
priv struct ApplicationIndex {
  by_position : Map[(Int32, Int32), @adx.ApplicationName]
  by_name : Map[String, (String, String)]
  ambiguous : Set[String]
}

///|
fn printable_app_part(text : String) -> Bool {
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
fn checked_applications(
  file : @adx.AdxFile,
) -> Result[ApplicationIndex, CurateError] {
  let app : ApplicationIndex = {
    by_position: Map([]),
    by_name: Map([]),
    ambiguous: Set([]),
  }
  for identity in file.application_names {
    let ri = identity.record
    let fi = identity.field
    if ri < 0 || ri >= file.document.records.length() {
      return Err(InvalidApplication(ri, fi))
    }
    let fields = file.document.records[ri]
    let key = (ri, fi)
    if fi < 0 || fi >= fields.length() || app.by_position.contains(key) {
      return Err(InvalidApplication(ri, fi))
    }
    let parts = (
      @model.canonical_name(identity.program),
      @model.canonical_name(identity.name),
    )
    let full = "APP_" + parts.0 + "_" + parts.1
    if !printable_app_part(identity.program) ||
      !printable_app_part(identity.name) ||
      @model.canonical_name(fields[fi].name) != full {
      return Err(InvalidApplication(ri, fi))
    }
    app.by_position[key] = identity
    match app.by_name.get(full) {
      Some(prior) if prior != parts => app.ambiguous.add(full)
      _ => app.by_name[full] = parts
    }
  }
  Ok(app)
}
