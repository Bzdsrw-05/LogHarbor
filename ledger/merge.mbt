///|
pub(all) struct LedgerMerge {
  file : @adx.AdxFile
  merge : @reconcile.MergeResult
  header_changes : Array[HeaderChange]
} derive(Debug)

///|
priv struct MappedSource {
  file : @adx.AdxFile
  applications : Map[(Int32, Int32), @adx.ApplicationName]
}

///|
fn setup_mapping(
  file : @adx.AdxFile,
  side : @reconcile.InputSide,
) -> MappedSource raise LedgerError {
  let applications : Map[(Int32, Int32), @adx.ApplicationName] = Map([])
  for entry in file.application_names {
    let ri = entry.record
    let fi = entry.field
    if ri < 0 ||
      ri >= file.document.records.length() ||
      fi < 0 ||
      fi >= file.document.records[ri].length() {
      raise InvalidHeader(side, 0, "APP name mapping points outside its source")
    }
    let name = @model.canonical_name(file.document.records[ri][fi].name)
    let joined = @model.canonical_name(
      "APP_" + entry.program + "_" + entry.name,
    )
    if name != joined || applications.contains((ri, fi)) {
      raise InvalidHeader(
        side,
        file.document.records[ri][fi].line,
        "invalid or repeated APP name mapping",
      )
    }
    applications[(ri, fi)] = entry
  }
  { file, applications, }
}

///|
fn application_names(
  left : MappedSource,
  right : MappedSource,
) -> (@reconcile.InputSide, Int32, Int32) -> (String, String)? {
  (side, record, field) => {
    let source = if side == Left { left } else { right }
    source.applications
    .get((record, field))
    .map(name => (name.program, name.name))
  }
}

///|
/// Compare two logs using their original ADX APP program and field names.
pub fn compare_files(
  left : @adx.AdxFile,
  right : @adx.AdxFile,
  options~ : @reconcile.MatchOptions = @reconcile.default_options(),
) -> @reconcile.Report raise LedgerError {
  let lhs = setup_mapping(left, Left)
  let rhs = setup_mapping(right, Right)
  match
    @reconcile.analyze(
      left.document.records,
      right.document.records,
      options~,
      application_name=application_names(lhs, rhs),
    ) {
    Ok(report) => report
    Err(error) => raise ReconcileFailed(error)
  }
}

///|
fn append_app_names(
  mappings : Array[@adx.ApplicationName],
  left : MappedSource,
  right : MappedSource,
  output_record : Int32,
  output_offset : Int32,
  field : @model.Field,
  sources : Array[@reconcile.RecordSource],
) -> Unit raise LedgerError {
  let field_name = @model.canonical_name(field.name)
  let mut choice : @adx.ApplicationName? = None
  for source in sources {
    let input = if source.side == Left { left } else { right }
    let row = input.file.document.records[source.index]
    for offset, original in row {
      if @model.canonical_name(original.name) != field_name {
        continue
      }
      if input.applications.get((source.index, offset)) is Some(name) {
        if choice is Some(other) &&
          (
            @model.canonical_name(other.program) !=
            @model.canonical_name(name.program) ||
            @model.canonical_name(other.name) !=
            @model.canonical_name(name.name)
          ) {
          raise ConflictingApplicationIdentity(
            field_name,
            other.program,
            name.program,
          )
        }
        choice = Some(name)
      }
    }
  }
  if choice is Some(name) {
    mappings.push({ ..name, record: output_record, field: output_offset, })
  }
}

///|
/// Merge record-level reconciliation with header definitions and stable ADX
/// application identities. A conflicting definition aborts the whole output.
pub fn merge_files(
  left : @adx.AdxFile,
  right : @adx.AdxFile,
  options~ : @reconcile.MatchOptions = @reconcile.default_options(),
  policy~ : @reconcile.MergePolicy = PreserveBoth,
) -> LedgerMerge raise LedgerError {
  let plan = plan_header(left.document.header, right.document.header)
  let lhs = setup_mapping(left, Left)
  let rhs = setup_mapping(right, Right)
  let merged = match
    @reconcile.merge(
      left.document.records,
      right.document.records,
      options~,
      policy~,
      application_name=application_names(lhs, rhs),
    ) {
    Ok(merged) => merged
    Err(error) => raise ReconcileFailed(error)
  }
  let application_names = []
  for record_number, fields in merged.records {
    let provenance = merged.provenance[record_number]

    if provenance.sources.length() == 1 {
      let source = provenance.sources[0]
      let input = if source.side == Left { lhs } else { rhs }
      if fields == input.file.document.records[source.index] {
        for field_number in 0..<fields.length() {
          if input.applications.get((source.index, field_number)) is Some(name) {
            application_names.push({
              ..name,
              record: record_number,
              field: field_number,
            })
          }
        }
        continue
      }
    }
    let by_name : Map[String, Array[@reconcile.RecordSource]] = Map([])
    for origin in provenance.fields {
      by_name[@model.canonical_name(origin.name)] = origin.sources
    }
    for field_number, field in fields {
      let name = @model.canonical_name(field.name)
      if name.has_prefix("APP_") {
        let sources = by_name.get(name).unwrap_or(provenance.sources)
        append_app_names(
          application_names, lhs, rhs, record_number, field_number, field, sources,
        )
      }
    }
  }
  {
    file: {
      document: { header: plan.fields, records: merged.records, },
      application_names,
    },
    merge: merged,
    header_changes: plan.changes,
  }
}
