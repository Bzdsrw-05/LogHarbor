///|
/// Find an explicit program prefix only when exactly one configured program
/// accounts for the flat ADI spelling. Longest-prefix priority could assign
/// records to the wrong logger when two installed programs share a prefix.
pub fn resolve_application_names(
  document : @model.Document,
  programs~ : Array[String] = [],
) -> Array[@adx.ApplicationName] raise ProjectionError {
  let known : Map[String, String] = Map([])
  if @model.field_value(document.header, "PROGRAMID") is Some(program) {
    if @model.valid_extension_name(program) {
      known[@model.canonical_name(program)] = program
    }
  }
  for program in programs {
    if !@model.valid_extension_name(program) {
      raise CannotProject(
        None,
        0,
        "PROGRAMID",
        "invalid application program mapping",
      )
    }
    known[@model.canonical_name(program)] = program
  }
  let matches : Array[@adx.ApplicationName] = []
  for record_number, record in document.records {
    for field_number, field in record {
      let name = @model.canonical_name(field.name)
      if !name.has_prefix("APP_") {
        continue
      }
      let suffix = name[4:].to_owned()
      let mut match_program : String? = None
      let mut match_field = ""
      for canonical, program in known {
        let prefix = canonical + "_"
        if suffix.has_prefix(prefix) {
          let field_name = suffix[prefix.length():].to_owned()
          if !@model.valid_extension_name(field_name, allow_leading_space=true) {
            raise CannotProject(
              Some(record_number),
              field.line,
              field.name,
              "invalid app field name",
            )
          }
          if match_program is Some(_) {
            raise CannotProject(
              Some(record_number),
              field.line,
              field.name,
              "more than one configured program can account for this flat APP identifier",
            )
          }
          match_program = Some(program)
          match_field = field_name
        }
      }
      if match_program is Some(program) {
        matches.push({
          record: record_number,
          field: field_number,
          program,
          name: match_field,
        })
      }
    }
  }
  matches
}

///|
pub fn adi_to_adx(
  input : String,
  programs~ : Array[String] = [],
) -> String raise {
  let document = @adi.parse(input)
  let application_names = resolve_application_names(document, programs~)
  @adx.write(document, application_names~)
}

///|
pub fn adx_to_adi(
  input : String,
  policy~ : TextPolicy = Exact,
  allow_flat_app~ : Bool = false,
) -> (String, Array[Change]) raise {
  let projection = project_adi(@adx.parse_file(input), policy~, allow_flat_app~)
  (@adi.write(projection.document), projection.changes)
}
