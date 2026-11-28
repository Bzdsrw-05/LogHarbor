///|
fn decode_file(input : String, format : String) -> @adx.AdxFile raise {
  if format == "adx" {
    return @adx.parse_file(input)
  }
  let document = decode(input, format)
  let application_names = @exchange.resolve_application_names(document)
  { document, application_names, }
}

///|
fn source_json(src : @reconcile.RecordSource) -> Json {
  { "side": @debug.to_string(src.side), "index": src.index, "line": src.line }
}

///|
fn provenance_json(origin : @reconcile.RecordProvenance) -> Json {
  {
    "sources": Json::array(origin.sources.map(source_json)),
    "fields": Json::array(
      origin.fields.map(fn(field) {
        {
          "name": field.name,
          "sources": Json::array(field.sources.map(source_json)),
        }
      }),
    ),
  }
}

///|
pub fn merge_logs(
  left : String,
  left_format : String,
  right : String,
  right_format : String,
  output_format : String,
  tolerance_seconds : Int32,
  choice : String,
) -> String {
  let response : Json = try {
    let options : @reconcile.MatchOptions = {
      ..@reconcile.default_options(),
      tolerance_seconds,
    }
    let policy = match choice {
      "preserve" => @reconcile.PreserveBoth
      "left" => @reconcile.PreferLeft
      "right" => @reconcile.PreferRight
      _ => raise InvalidArgument("unsupported merge policy")
    }
    let result = @ledger.merge_files(
      decode_file(left, left_format),
      decode_file(right, right_format),
      policy~,
      options~,
    )
    let output = match output_format {
      "adi" => @adi.write(@exchange.project_adi(result.file).document)
      "adx" => @adx.write_file(result.file)
      _ => raise InvalidArgument("unsupported output format")
    }
    {
      "success": true,
      "output": output,
      "output_records": result.merge.records.length(),
      "matching": report_json(result.merge.report),
      "decisions": Json::array(
        result.merge.decisions.map(fn(decision) {
          {
            "group": decision.group,
            "kind": @debug.to_string(decision.kind),
            "conflicts": decision.conflicts,
          }
        }),
      ),
      "provenance": Json::array(result.merge.provenance.map(provenance_json)),
      "header_changes": Json::array(
        result.header_changes.map(fn(change) {
          {
            "action": @debug.to_string(change.action),
            "side": @debug.to_string(change.side),
            "original": maybe_field(Some(change.original)),
            "replacement": maybe_field(change.replacement),
          }
        }),
      ),
    }
  } catch {
    @ledger.InvalidHeader(side, line, message) =>
      {
        "success": false,
        "side": @debug.to_string(side),
        "line": line,
        "message": message,
      }
    @ledger.ConflictingDefinition(name, left, right) =>
      {
        "success": false,
        "field": name,
        "message": "Conflicting user field definitions",
        "left": maybe_field(Some(left)),
        "right": maybe_field(Some(right)),
      }
    @ledger.ConflictingApplicationIdentity(name, left, right) =>
      {
        "success": false,
        "field": name,
        "message": "Conflicting application identities",
        "left": left,
        "right": right,
      }
    @ledger.ReconcileFailed(err) =>
      { "success": false, "message": @debug.to_string(err) }
    error => error_json(error)
  }
  response.stringify()
}
