///|
fn lexical_compare(left : String, right : String) -> Int32 {
  let common = if left.length() < right.length() {
    left.length()
  } else {
    right.length()
  }
  for index = 0; index < common; index = index + 1 {
    let difference = left[index].to_int() - right[index].to_int()
    if difference != 0 {
      return difference
    }
  }
  left.length() - right.length()
}

///|
priv struct Projection {
  records : Array[Array[@model.Field]]
  source_indices : Array[Int32]
  applications : Array[@adx.ApplicationName]
  active_names : Set[String]
  removed : Map[String, Int32]
  groups : Array[Group]
  group_indices : Map[String, Int32]
}

///|
fn Projection::new() -> Projection {
  {
    records: [],
    source_indices: [],
    applications: [],
    active_names: Set([]),
    removed: Map([]),
    groups: [],
    group_indices: Map([]),
  }
}

///|
fn Projection::add_group(
  self : Projection,
  key : String,
  source : Int32,
) -> Unit {
  match self.group_indices.get(key) {
    Some(index) => self.groups[index].source_indices.push(source)
    None => {
      self.group_indices[key] = self.groups.length()
      self.groups.push({ key, source_indices: [source], })
    }
  }
}

///|
fn Projection::add_record(
  self : Projection,
  index : Int32,
  record : Array[@model.Field],
  policy : FieldPolicy,
  app : Map[(Int32, Int32), @adx.ApplicationName],
) -> Result[Unit, CurateError] {
  let target_record = self.records.length()
  let projected : Array[@model.Field] = []
  for offset, field in record {
    let name = @model.canonical_name(field.name)
    let identity = app.get((index, offset))
    if name.has_prefix("APP_") && !portable_field_name(name) && identity is None {
      return Err(InvalidApplication(index, offset))
    }
    if policy.keeps(name) {
      if identity is Some(identity) {
        self.applications.push({
          ..identity,
          record: target_record,
          field: projected.length(),
        })
      }
      self.active_names.add(name)
      projected.push(field)
    } else {
      tally(self.removed, name)
    }
  }
  if record.length() > 0 && projected.is_empty() {
    return Err(EmptyProjectedRecord(index))
  }
  self.records.push(projected)
  self.source_indices.push(index)
  Ok(())
}

///|
fn Projection::make_preview(
  self : Projection,
  input_records : Int32,
  disclose_group_keys : Bool,
) -> Preview {
  let names : Array[(String, Int32)] = []
  for name, count in self.removed {
    names.push((name, count))
  }
  names.sort_by(fn(left, right) { lexical_compare(left.0, right.0) })
  let groups = if disclose_group_keys {
    self.groups.sort_by(fn(left, right) { lexical_compare(left.key, right.key) })
    self.groups
  } else {
    self.groups.map(fn(group) { { ..group, key: "", } })
  }
  {
    input_records,
    selected_records: self.records.length(),
    redacted_fields: names,
    groups,
  }
}

///|
/// Select and project a standalone archive. Record data and source indices are
/// in source order. Groups are key-sorted, unless a key is redacted, in which
/// case groups are shown in discovery order with their keys omitted.
pub fn select(
  file : @adx.AdxFile,
  selection~ : Selection = Selection::all(),
  redaction~ : Redaction = Redaction::keep_all(),
  group_by~ : GroupBy = Unpartitioned,
) -> Result[Archive, CurateError] {
  let filter = match Filter::new(selection) {
    Ok(filter) => filter
    Err(error) => return Err(error)
  }
  let app = match checked_applications(file) {
    Ok(app) => app
    Err(error) => return Err(error)
  }
  let policy = match FieldPolicy::prepare(redaction, app) {
    Ok(policy) => policy
    Err(error) => return Err(error)
  }
  let projected = Projection::new()
  for index, record in file.document.records {
    let facets = read_facets(record)
    if filter.matches(facets) {
      match projected.add_record(index, record, policy, app.by_position) {
        Ok(_) => projected.add_group(group_key(facets, group_by), index)
        Err(error) => return Err(error)
      }
    }
  }
  let header = match
    preserve_header(
      file.document.header,
      policy,
      projected.active_names,
      projected.removed,
    ) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let disclose_group_keys = group_field(group_by)
    .map(fn(name) { policy.keeps(name) })
    .unwrap_or(true)
  Ok({
    file: {
      document: { header, records: projected.records, },
      application_names: projected.applications,
    },
    source_indices: projected.source_indices,
    preview: projected.make_preview(
      file.document.records.length(),
      disclose_group_keys,
    ),
  })
}
