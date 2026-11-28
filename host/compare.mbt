///|
fn maybe_field(field : @model.Field?) -> Json {
  match field {
    Some(value) =>
      {
        "name": value.name,
        "type": value.type_code.unwrap_or(""),
        "value": value.value,
        "line": value.line,
      }
    None => Json::null()
  }
}

///|
fn report_json(report : @reconcile.Report) -> Json {
  {
    "success": true,
    "checked_pairs": report.checked_pairs,
    "left_only": report.left_only,
    "right_only": report.right_only,
    "identity_issues": Json::array(
      report.identity_issues.map(fn(issue) {
        {
          "side": @debug.to_string(issue.source.side),
          "index": issue.source.index,
          "line": issue.source.line,
          "field": issue.field,
          "reason": issue.reason,
        }
      }),
    ),
    "groups": Json::array(
      report.groups.map(fn(group) {
        {
          "kind": @debug.to_string(group.kind),
          "left": group.left,
          "right": group.right,
          "candidates": Json::array(
            group.candidates.map(fn(candidate) {
              {
                "left": candidate.left,
                "right": candidate.right,
                "gap_seconds": candidate.gap_seconds,
                "review": candidate.review_reasons.map(fn(reason) {
                  @debug.to_string(reason)
                }),
              }
            }),
          ),
          "differences": Json::array(
            group.differences.map(fn(change) {
              {
                "field": change.name,
                "kind": @debug.to_string(change.kind),
                "left": maybe_field(change.left),
                "right": maybe_field(change.right),
              }
            }),
          ),
        }
      }),
    ),
  }
}

///|
pub fn compare_logs(
  left : String,
  left_format : String,
  right : String,
  right_format : String,
  tolerance_seconds : Int32,
) -> String {
  let response : Json = try {
    let left_document = decode(left, left_format)
    let right_document = decode(right, right_format)
    let options : @reconcile.MatchOptions = {
      ..@reconcile.default_options(),
      tolerance_seconds,
    }
    match
      @reconcile.analyze(
        left_document.records,
        right_document.records,
        options~,
      ) {
      Ok(report) => report_json(report)
      Err(error) => { "success": false, "message": @debug.to_string(error) }
    }
  } catch {
    error => error_json(error)
  }
  response.stringify()
}
