///|
pub(all) enum TextPolicy {
  Exact
  PortableAscii
  UseAsciiCompanions
} derive(Eq, Debug)

///|
pub(all) enum ChangeKind {
  RenamedInternationalField
  RetypedExtension
  RemovedIdenticalCompanion
  UsedAsciiCompanion
  NormalizedLineBreaks
  FlattenedApplicationIdentity
} derive(Eq, Debug)

///|
pub(all) struct Change {
  kind : ChangeKind
  record : Int32?
  source : String
  target : String
} derive(Debug)

///|
pub(all) struct Projection {
  document : @model.Document
  changes : Array[Change]
} derive(Debug)

///|
pub suberror ProjectionError {
  CannotProject(Int32?, Int32, String, String)
} derive(Debug)

///|
fn is_adi_text(text : String) -> Bool {
  for c in text {
    if (c < ' ' || c > '~') && c != '\r' && c != '\n' {
      return false
    }
  }
  true
}

///|
fn break_normalized(text : String) -> String {
  let result = StringBuilder()
  let mut pending_cr = false
  for c in text {
    if pending_cr {
      result.write_string("\r\n")
      pending_cr = false
      if c == '\n' {
        continue
      }
    }
    match c {
      '\n' => result.write_string("\r\n")
      '\r' => pending_cr = true
      _ => result.write_char(c)
    }
  }
  if pending_cr {
    result.write_string("\r\n")
  }
  result.to_string()
}

///|
fn narrow_type(code : String) -> String {
  match code {
    "I" => "S"
    "G" => "M"
    _ => code
  }
}

///|
fn definition_key(field : @model.Field) -> String? {
  if !@model.canonical_name(field.name).has_prefix("USERDEF") {
    return None
  }
  Some(
    match field.value.split_once(",") {
      Some((name, _)) => @model.canonical_name(name.to_owned())
      None => @model.canonical_name(field.value)
    },
  )
}

///|
fn field_narrowing(field : @model.Field) -> (String, String)? {
  let kind = field.type_code.map(@model.canonical_name).unwrap_or("")
  let narrow = narrow_type(kind)
  if kind == narrow {
    None
  } else {
    Some((kind, narrow))
  }
}

///|
fn add_change(
  changes : Array[Change],
  kind : ChangeKind,
  record : Int32?,
  source : String,
  target : String,
) -> Unit {
  changes.push({ kind, record, source, target, })
}

///|
fn normalize_breaks(
  field : @model.Field,
  record : Int32?,
  changes : Array[Change],
) -> @model.Field {
  if !field.value.contains("\r") && !field.value.contains("\n") {
    return field
  }
  let value = break_normalized(field.value)
  if value == field.value {
    return field
  }
  add_change(changes, NormalizedLineBreaks, record, field.name, field.name)
  { ..field, value, }
}

///|
fn project_international(
  original : @model.Field,
  fields : Map[String, @model.Field],
  record : Int32,
  policy : TextPolicy,
  changes : Array[Change],
) -> @model.Field? raise ProjectionError {
  let name = @model.canonical_name(original.name)
  let base = name[:name.length() - 5].to_owned()
  if policy == Exact {
    raise CannotProject(
      Some(record),
      original.line,
      original.name,
      "this standard field is restricted to ADX",
    )
  }
  let candidate = break_normalized(original.value)
  match fields.get(base) {
    Some(ascii) => {
      if !is_adi_text(ascii.value) {
        raise CannotProject(
          Some(record),
          ascii.line,
          ascii.name,
          "the selected ASCII companion contains unsupported characters",
        )
      }
      if break_normalized(ascii.value) == candidate {
        add_change(
          changes,
          RemovedIdenticalCompanion,
          Some(record),
          original.name,
          ascii.name,
        )
      } else if policy == UseAsciiCompanions {
        add_change(
          changes,
          UsedAsciiCompanion,
          Some(record),
          original.name,
          ascii.name,
        )
      } else {
        raise CannotProject(
          Some(record),
          original.line,
          original.name,
          "different values in the international field and its ASCII companion",
        )
      }
      None
    }
    None => {
      if !is_adi_text(candidate) {
        raise CannotProject(
          Some(record),
          original.line,
          original.name,
          "no lossless ASCII conversion or supplied companion",
        )
      }
      add_change(
        changes,
        RenamedInternationalField,
        Some(record),
        original.name,
        base,
      )
      if candidate != original.value {
        add_change(changes, NormalizedLineBreaks, Some(record), base, base)
      }
      Some({ ..original, name: base, value: candidate, type_code: None, })
    }
  }
}

///|
fn verify_adi_application_identity(
  file : @adx.AdxFile,
  allow_flat_app : Bool,
  changes : Array[Change],
) -> Unit raise ProjectionError {
  let by_name : Map[String, (String, String)] = Map([])
  for identity in file.application_names {
    let ri = identity.record
    let fi = identity.field
    if ri < 0 ||
      ri >= file.document.records.length() ||
      fi < 0 ||
      fi >= file.document.records[ri].length() {
      raise CannotProject(
        None,
        0,
        "APP",
        "application identity outside the source log",
      )
    }
    let field = file.document.records[ri][fi]
    let map_key = @model.canonical_name(field.name)
    if !@model.valid_extension_name(map_key, allow_leading_space=true) {
      raise CannotProject(
        Some(ri),
        field.line,
        field.name,
        "ADX application identity contains characters forbidden in an ADI field name",
      )
    }
    let parts = (
      @model.canonical_name(identity.program),
      @model.canonical_name(identity.name),
    )
    if map_key != "APP_" + parts.0 + "_" + parts.1 {
      raise CannotProject(
        Some(ri),
        field.line,
        field.name,
        "application identity does not match field",
      )
    }
    match by_name.get(map_key) {
      Some(prior) if prior != parts =>
        raise CannotProject(
          Some(ri),
          field.line,
          field.name,
          "distinct ADX application fields collide in the single ADI field identifier",
        )
      _ => by_name[map_key] = parts
    }
  }
  let header_program = @model.field_value(file.document.header, "PROGRAMID")
    .map(@model.canonical_name)
    .unwrap_or("")
  for identity in file.application_names {
    let ri = identity.record
    let field = file.document.records[ri][identity.field]
    let name = @model.canonical_name(field.name)
    let program = @model.canonical_name(identity.program)
    let item = @model.canonical_name(identity.name)
    let header_can_split = !header_program.is_empty() &&
      name.has_prefix("APP_" + header_program + "_")
    let safely_recovers = if header_can_split {
      header_program == program
    } else {
      !program.contains("_") && !item.contains("_")
    }
    if !safely_recovers {
      if !allow_flat_app {
        raise CannotProject(
          Some(ri),
          field.line,
          field.name,
          "ADI cannot preserve the separate APP names without an explicit program mapping",
        )
      }
      add_change(
        changes,
        FlattenedApplicationIdentity,
        Some(ri),
        identity.program + "/" + identity.name,
        field.name,
      )
    }
  }
}

///|
/// Produce an ADI-oriented document and a complete record of transformations.
/// The exact policy reports the first field requiring loss or a type change.
pub fn project_adi(
  file : @adx.AdxFile,
  policy~ : TextPolicy = Exact,
  allow_flat_app~ : Bool = false,
) -> Projection raise ProjectionError {
  let changes : Array[Change] = []
  verify_adi_application_identity(file, allow_flat_app, changes)
  let header = []
  let narrowed_users : Map[String, String] = Map([])
  for original in file.document.header {
    let field = match field_narrowing(original) {
      Some((_, narrow)) => {
        if policy == Exact {
          raise CannotProject(
            None,
            original.line,
            original.name,
            "international header type is ADX-only",
          )
        }
        if definition_key(original) is Some(key) {
          narrowed_users[key] = narrow
        }
        add_change(
          changes,
          RetypedExtension,
          None,
          original.name,
          original.name,
        )
        { ..original, type_code: Some(narrow), }
      }
      None => original
    }
    if !is_adi_text(field.value) {
      raise CannotProject(
        None,
        field.line,
        field.name,
        "header contains non-ASCII data",
      )
    }
    header.push(normalize_breaks(field, None, changes))
  }
  let records = []
  for record_number, fields in file.document.records {
    let lookup : Map[String, @model.Field] = Map([])
    for field in fields {
      let name = @model.canonical_name(field.name)
      if lookup.contains(name) {
        raise CannotProject(
          Some(record_number),
          field.line,
          field.name,
          "repeated field cannot be projected without choosing a value",
        )
      }
      lookup[name] = field
    }
    let projected = []
    for original in fields {
      let name = @model.canonical_name(original.name)
      if @catalog.adx_only_field(name) {
        if project_international(
            original, lookup, record_number, policy, changes,
          )
          is Some(field) {
          projected.push(field)
        }
        continue
      }
      let field = match field_narrowing(original) {
        Some((_, narrow)) => {
          if policy == Exact {
            raise CannotProject(
              Some(record_number),
              original.line,
              original.name,
              "international application data type is ADX-only",
            )
          }
          add_change(
            changes,
            RetypedExtension,
            Some(record_number),
            original.name,
            original.name,
          )
          { ..original, type_code: Some(narrow), }
        }
        None => original
      }
      if !is_adi_text(field.value) {
        let reason = if narrowed_users.contains(name) {
          "international user-defined field contains non-ASCII data"
        } else {
          "field contains non-ASCII data"
        }
        raise CannotProject(Some(record_number), field.line, field.name, reason)
      }
      projected.push(normalize_breaks(field, Some(record_number), changes))
    }
    records.push(projected)
  }
  { document: { header, records, }, changes, }
}
