///|
fn selection_value(value : String) -> String? {
  if value.is_empty() {
    None
  } else {
    Some(value)
  }
}

///|
fn tokens(value : String) -> Array[String] {
  if value.is_empty() {
    []
  } else {
    value.split(",").map(fn(item) { item.to_owned() }).collect()
  }
}

///|
pub fn archive_log(
  input : String,
  format : String,
  output_format : String,
  from : String,
  through : String,
  stations : String,
  prefix : String,
  bands : String,
  modes : String,
  keep : String,
  drop : String,
  by : String,
  preview_only : Bool,
) -> String {
  let response : Json = try {
    let file = decode_file(input, format)
    let selection : @curate.Selection = {
      date_from: selection_value(from),
      date_through: selection_value(through),
      stations: tokens(stations),
      call_prefixes: tokens(prefix),
      bands: tokens(bands),
      modes: tokens(modes),
    }
    let redaction : @curate.Redaction = {
      allow_fields: selection_value(keep).map(tokens),
      drop_fields: tokens(drop),
      drop_unused_definitions: true,
    }
    let group_by : @curate.GroupBy = match by {
      "" => Unpartitioned
      "year" => Year
      "station" => Station
      "band" => Band
      "mode" => Mode
      _ => raise InvalidArgument("unknown archive grouping")
    }
    match @curate.select(file, selection~, redaction~, group_by~) {
      Ok(result) => {
        let content = if preview_only {
          ""
        } else {
          match (format, output_format) {
            ("adi", "adi") => @adi.write(result.file.document)
            ("adx", "adi") =>
              @adi.write(@exchange.project_adi(result.file).document)
            (_, "adx") => @adx.write_file(result.file)
            _ => raise InvalidArgument("unsupported output format")
          }
        }
        {
          "success": true,
          "output": content,
          "input_records": result.preview.input_records,
          "selected_records": result.preview.selected_records,
          "source_indices": result.source_indices,
          "redacted_fields": Json::array(
            result.preview.redacted_fields.map(fn(pair) {
              { "field": pair.0, "removed": pair.1 }
            }),
          ),
          "groups": Json::array(
            result.preview.groups.map(fn(group) {
              { "key": group.key, "source_indices": group.source_indices }
            }),
          ),
        }
      }
      Err(error) => { "success": false, "message": @debug.to_string(error) }
    }
  } catch {
    error => error_json(error)
  }
  response.stringify()
}
