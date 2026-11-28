///|
fn error_json(error : Error) -> Json {
  match error {
    @adi.Problem(kind, position, message) =>
      {
        "success": false,
        "format": "adi",
        "line": position.line,
        "column": position.column,
        "byte_offset": position.offset.to_string(),
        "code": @debug.to_string(kind),
        "message": message,
      }
    @adx.InvalidAdx(line, column, message) =>
      {
        "success": false,
        "format": "adx",
        "line": line,
        "column": column,
        "message": message,
      }
    @exchange.CannotProject(record, line, field, message) =>
      {
        "success": false,
        "record": index_or_null(record),
        "line": line,
        "field": field,
        "message": message,
      }
    InvalidArgument(message) | @stream.Configuration(message) =>
      { "success": false, "message": message }
    _ => { "success": false, "message": error.to_string() }
  }
}

///|
priv suberror HostError {
  InvalidArgument(String)
}

///|
fn decode(text : String, format : String) -> @model.Document raise {
  match format {
    "adi" => @adi.parse(text)
    "adx" => @adx.parse(text)
    _ => raise InvalidArgument("unsupported input format " + format)
  }
}

///|
fn fields_as_json(fields : Array[@model.Field]) -> Json {
  Json::array(
    fields.map(fn(field) {
      {
        "name": field.name,
        "type": field.type_code.unwrap_or(""),
        "value": field.value,
        "line": field.line,
      }
    }),
  )
}

///|
pub fn inspect_log(text : String, format : String, detail : Bool) -> String {
  let response : Json = try {
    let document = decode(text, format)
    let records = if detail { document.records.map(fields_as_json) } else { [] }
    {
      "success": true,
      "format": format,
      "header": fields_as_json(document.header),
      "record_count": document.records.length(),
      "records": Json::array(records),
    }
  } catch {
    error => error_json(error)
  }
  response.stringify()
}

///|
pub fn validate_log(
  text : String,
  format : String,
  export_intent : Bool,
) -> String {
  let response : Json = try {
    let direction = if export_intent {
      @catalog.Export
    } else {
      @catalog.Import
    }
    let (document, issues) = if format == "adx" {
      let file = @adx.parse_file(text)
      let names : Map[(Int32, Int32), (String, String)] = Map([])
      for item in file.application_names {
        names[(item.record, item.field)] = (item.program, item.name)
      }
      (
        file.document,
        @catalog.validate(
          file.document,
          application_name=(record, field) => names.get((record, field)),
          direction~,
        ),
      )
    } else {
      let decoded = decode(text, format)
      (decoded, @catalog.validate(decoded, direction~))
    }
    {
      "success": true,
      "format": format,
      "record_count": document.records.length(),
      "issue_count": issues.length(),
      "issues": Json::array(
        issues.map(fn(issue) {
          {
            "record": index_or_null(issue.record),
            "field": issue.field,
            "line": issue.line,
            "code": @debug.to_string(issue.code),
            "message": issue.message,
          }
        }),
      ),
    }
  } catch {
    error => error_json(error)
  }
  response.stringify()
}

///|
pub fn convert_log(
  text : String,
  input_format : String,
  output_format : String,
  requested_policy : String,
  program_list : String,
  allow_flat_app : Bool,
) -> String {
  let response : Json = try {
    let policy = match requested_policy {
      "exact" => @exchange.Exact
      "ascii" => @exchange.PortableAscii
      "companions" => @exchange.UseAsciiCompanions
      _ => raise InvalidArgument("unsupported text policy")
    }
    let programs = if program_list.is_empty() {
      []
    } else {
      program_list.split("\n").map(fn(view) { view.to_owned() }).collect()
    }
    let (output, changes) : (String, Array[@exchange.Change]) = match
      (input_format, output_format) {
      ("adi", "adi") => (@adi.write(@adi.parse(text)), [])
      ("adx", "adx") => (@adx.write_file(@adx.parse_file(text)), [])
      ("adi", "adx") => (@exchange.adi_to_adx(text, programs~), [])
      ("adx", "adi") => @exchange.adx_to_adi(text, policy~, allow_flat_app~)
      _ => raise InvalidArgument("unsupported format conversion")
    }
    {
      "success": true,
      "output": output,
      "changes": Json::array(
        changes.map(fn(change) {
          {
            "kind": @debug.to_string(change.kind),
            "record": index_or_null(change.record),
            "source": change.source,
            "target": change.target,
          }
        }),
      ),
    }
  } catch {
    error => error_json(error)
  }
  response.stringify()
}

///|
fn index_or_null(index : Int32?) -> Json {
  match index {
    Some(value) => Json(value)
    None => Json::null()
  }
}
