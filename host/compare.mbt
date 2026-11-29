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
fn candidate_json(candidate : @reconcile.Candidate) -> Json {
  let review : Array[String] = []
  let conflicts : Array[Json] = []
  for reason in candidate.review_reasons {
    match reason {
      @reconcile.ApplicationIdentityConflict(field, left, right) => {
        review.push("ApplicationIdentityConflict")
        conflicts.push({
          "field": field,
          "left": { "program": left.0, "name": left.1 },
          "right": { "program": right.0, "name": right.1 },
        })
      }
      _ => review.push(@debug.to_string(reason))
    }
  }
  let value : Map[String, Json] = Map([
    ("left", Json(candidate.left)),
    ("right", Json(candidate.right)),
    ("gap_seconds", Json(candidate.gap_seconds)),
    ("review", Json::array(review.map(text => Json(text)))),
  ])
  if !conflicts.is_empty() {
    value["application_conflicts"] = Json::array(conflicts)
  }
  Json::object(value)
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
          "candidates": Json::array(group.candidates.map(candidate_json)),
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
    let options : @reconcile.MatchOptions = {
      ..@reconcile.default_options(),
      tolerance_seconds,
    }
    report_json(
      @ledger.compare_files(
        decode_file(left, left_format),
        decode_file(right, right_format),
        options~,
      ),
    )
  } catch {
    @ledger.ReconcileFailed(error) =>
      { "success": false, "message": @debug.to_string(error) }
    error => error_json(error)
  }
  response.stringify()
}
