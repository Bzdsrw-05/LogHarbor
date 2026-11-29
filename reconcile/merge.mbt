///|
fn field_map(record : Array[@model.Field]) -> Map[String, @model.Field] {
  let fields : Map[String, @model.Field] = Map([])
  for field in record {
    fields[@model.canonical_name(field.name)] = field
  }
  fields
}

///|
fn equal_value(name : String, left : String, right : String) -> Bool {
  if left == right {
    return true
  }
  match name {
    "CALL"
    | "STATION_CALLSIGN"
    | "OPERATOR"
    | "BAND"
    | "BAND_RX"
    | "MODE"
    | "SUBMODE" =>
      match (identity_token(left), identity_token(right)) {
        (Some(left_value), Some(incoming)) => left_value == incoming
        _ => false
      }
    "FREQ" | "FREQ_RX" => @catalog.decimal_equal(left, right)
    _ => false
  }
}

///|
fn compatible_types(left : String?, right : String?) -> Bool {
  match (left, right) {
    (Some(left_value), Some(incoming)) =>
      left_value.to_upper() == incoming.to_upper()
    _ => true
  }
}

///|
fn fields_equivalent(
  name : String,
  left : @model.Field,
  right : @model.Field,
) -> Bool {
  compatible_types(left.type_code, right.type_code) &&
  equal_value(name, left.value, right.value)
}

///|
fn compare_fields(
  left : Array[@model.Field],
  right : Array[@model.Field],
  candidate : Candidate,
  application_name : (InputSide, Int32, Int32) -> (String, String)?,
) -> Array[FieldDifference] {
  let left_fields = field_map(left)
  let right_offsets : Map[String, Int32] = Map([])
  for offset, field in right {
    right_offsets[@model.canonical_name(field.name)] = offset
  }
  let result : Array[FieldDifference] = []
  for offset, field in left {
    let name = @model.canonical_name(field.name)
    match right_offsets.get(name) {
      None =>
        result.push({ name, kind: LeftOnly, left: Some(field), right: None, })
      Some(right_offset) => {
        let other = right[right_offset]
        let identity_conflict = match
          (
            application_name(Left, candidate.left, offset),
            application_name(Right, candidate.right, right_offset),
          ) {
          (Some(left_name), Some(right_name)) if @model.canonical_name(
              left_name.0,
            ) !=
            @model.canonical_name(right_name.0) ||
            @model.canonical_name(left_name.1) !=
            @model.canonical_name(right_name.1) => {
            candidate.review_reasons.push(
              ApplicationIdentityConflict(name, left_name, right_name),
            )
            true
          }
          _ => false
        }
        if identity_conflict ||
          field.value != other.value ||
          field.type_code != other.type_code {
          let kind = if !identity_conflict &&
            fields_equivalent(name, field, other) {
            Equivalent
          } else {
            Conflict
          }
          result.push({ name, kind, left: Some(field), right: Some(other), })
        }
      }
    }
  }
  for field in right {
    let name = @model.canonical_name(field.name)
    if !left_fields.contains(name) {
      result.push({ name, kind: RightOnly, left: None, right: Some(field), })
    }
  }
  result
}

///|
fn origin(
  side : InputSide,
  index : Int32,
  field : @model.Field,
) -> RecordSource {
  { side, index, line: field.line, }
}

///|
fn unchanged_record(
  record : Array[@model.Field],
  side : InputSide,
  index : Int32,
) -> RecordProvenance {
  {
    sources: [source_of(record, side, index)],
    fields: record.map(field => {
      name: field.name,
      sources: [origin(side, index, field)],
    }),
  }
}

///|
fn combine(
  left : Array[@model.Field],
  right : Array[@model.Field],
  left_index : Int32,
  right_index : Int32,
  policy : MergePolicy,
) -> (Array[@model.Field], RecordProvenance) {
  let left_fields = field_map(left)
  let right_fields = field_map(right)
  let records : Array[@model.Field] = []
  let fields : Array[FieldProvenance] = []
  for field in left {
    let name = @model.canonical_name(field.name)
    let left_origin = origin(Left, left_index, field)
    let (selected, sources) = match right_fields.get(name) {
      None => (field, [left_origin])
      Some(incoming) => {
        let right_origin = origin(Right, right_index, incoming)
        if fields_equivalent(name, field, incoming) {
          // Preserve an explicit data type or the left spelling when both
          // sources carry the same semantic value.
          let chosen = if field.type_code is None &&
            incoming.type_code is Some(_) {
            incoming
          } else {
            field
          }
          (chosen, [left_origin, right_origin])
        } else if policy == PreferRight {
          (incoming, [right_origin])
        } else {
          (field, [left_origin])
        }
      }
    }
    records.push(selected)
    fields.push({ name: selected.name, sources, })
  }
  for incoming in right {
    if !left_fields.contains(@model.canonical_name(incoming.name)) {
      records.push(incoming)
      fields.push({
        name: incoming.name,
        sources: [origin(Right, right_index, incoming)],
      })
    }
  }
  (
    records,
    {
      sources: [
        source_of(left, Left, left_index),
        source_of(right, Right, right_index),
      ],
      fields,
    },
  )
}

///|
fn conflict_names(group : MatchGroup) -> Array[String] {
  let names : Array[String] = []
  for change in group.differences {
    if change.kind == Conflict {
      names.push(change.name)
    }
  }
  names
}

///|
fn decide(
  group : MatchGroup,
  conflicts : Array[String],
  policy : MergePolicy,
) -> DecisionKind {
  match group.kind {
    Ambiguous => KeptAmbiguous
    Review => KeptForReview
    Exact | Near =>
      if !conflicts.is_empty() && policy == PreserveBoth {
        KeptConflicting
      } else {
        Combined
      }
  }
}

///|
/// Import the second log into the first. Left records remain in input order,
/// matched incoming fields are added to their corresponding left record, and
/// all unmerged incoming records are appended in incoming order. Review and
/// ambiguous groups are always retained intact. A qualified APP identity
/// conflict requires review even under a preference policy.
pub fn merge(
  left : Array[Array[@model.Field]],
  right : Array[Array[@model.Field]],
  options~ : MatchOptions = default_options(),
  policy~ : MergePolicy = PreserveBoth,
  application_name~ : (InputSide, Int32, Int32) -> (String, String)? = (_, _, _) => {
    None
  },
) -> Result[MergeResult, ReconcileError] {
  let report = match analyze(left, right, options~, application_name~) {
    Ok(report) => report
    Err(error) => return Err(error)
  }
  let decisions : Array[MergeDecision] = []
  let merged_with : Array[Int32?] = Array::make(left.length(), None)
  let right_consumed = Array::make(right.length(), false)
  for index, group in report.groups {
    let conflicts = conflict_names(group)
    let kind = decide(group, conflicts, policy)
    decisions.push({ group: index, kind, conflicts, })
    if kind == Combined {
      merged_with[group.left[0]] = Some(group.right[0])
      right_consumed[group.right[0]] = true
    }
  }
  let records : Array[Array[@model.Field]] = []
  let provenance : Array[RecordProvenance] = []
  for index, left_value in left {
    match merged_with[index] {
      None => {
        records.push(left_value.copy())
        provenance.push(unchanged_record(left_value, Left, index))
      }
      Some(right_index) => {
        let (record, origins) = combine(
          left_value,
          right[right_index],
          index,
          right_index,
          policy,
        )
        records.push(record)
        provenance.push(origins)
      }
    }
  }
  for index, incoming in right {
    if !right_consumed[index] {
      records.push(incoming.copy())
      provenance.push(unchanged_record(incoming, Right, index))
    }
  }
  Ok({ records, provenance, report, decisions, })
}
