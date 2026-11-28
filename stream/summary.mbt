///|
pub suberror StreamError {
  Configuration(String)
  EmptyChunk
  EmptySelection
  OutputLimit
} derive(Debug)

///|
pub extend StreamError with @debug.Debug::{to_repr}

///|
pub(all) enum DiagnosticKind {
  MissingCall
  MissingDate
  InvalidDate
} derive(Eq, Debug)

///|
pub extend DiagnosticKind with Eq::{equal, not_equal}

///|
pub extend DiagnosticKind with @debug.Debug::{to_repr}

///|
/// Source record index is zero-based; the source line is one-based.
pub(all) struct Diagnostic {
  kind : DiagnosticKind
  record : Int64
  line : Int32
} derive(Eq, Debug)

///|
pub extend Diagnostic with Eq::{equal, not_equal}

///|
pub extend Diagnostic with @debug.Debug::{to_repr}

///|
pub(all) struct Tally {
  values : Array[(String, Int64)]
  overflow : Int64
  missing : Int64
} derive(Debug)

///|
pub extend Tally with @debug.Debug::{to_repr}

///|
pub(all) struct Summary {
  records : Int64
  first_date : Date?
  last_date : Date?
  calls : Tally
  bands : Tally
  modes : Tally
} derive(Debug)

///|
pub extend Summary with @debug.Debug::{to_repr}

///|
pub(all) struct Report {
  header : Array[@model.Field]
  input : Summary
  selected : Summary
  diagnostics : Array[Diagnostic]
  omitted_diagnostics : Int64
  bytes_written : Int64
}

///|
pub(all) struct AuditLimits {
  max_keys : Int32
  max_diagnostics : Int32
  max_key_bytes : Int32
}

///|
pub fn AuditLimits::standard() -> AuditLimits {
  { max_keys: 128, max_diagnostics: 256, max_key_bytes: 64, }
}

///|
priv struct Counter {
  buckets : Map[String, Int64]
  mut overflow : Int64
  mut missing : Int64
}

///|
fn Counter::new() -> Counter {
  { buckets: Map([]), overflow: 0L, missing: 0L, }
}

///|
fn Counter::add(self : Counter, text : String?, limits : AuditLimits) -> Unit {
  guard text is Some(value) else {
    self.missing += 1L
    return
  }
  if value.length() > limits.max_key_bytes {
    self.overflow += 1L
    return
  }
  let key = @model.canonical_name(value)
  match self.buckets.get(key) {
    Some(previous) => self.buckets[key] = previous + 1L
    None =>
      if self.buckets.length() < limits.max_keys {
        self.buckets[key] = 1L
      } else {
        self.overflow += 1L
      }
  }
}

///|
fn Counter::tally(self : Counter) -> Tally {
  let values = []
  for key, count in self.buckets {
    values.push((key, count))
  }
  values.sort_by((left, right) => left.0.compare(right.0))
  { values, overflow: self.overflow, missing: self.missing, }
}

///|
priv struct Statistics {
  mut records : Int64
  mut first_date : Date?
  mut last_date : Date?
  calls : Counter
  bands : Counter
  modes : Counter
}

///|
fn Statistics::new() -> Statistics {
  {
    records: 0L,
    first_date: None,
    last_date: None,
    calls: Counter::new(),
    bands: Counter::new(),
    modes: Counter::new(),
  }
}

///|
fn Statistics::observe(
  self : Statistics,
  record : Array[@model.Field],
  date : Date?,
  band : String?,
  limits : AuditLimits,
) -> Unit {
  self.records += 1L
  self.calls.add(nonempty_field(record, "CALL"), limits)
  self.bands.add(band, limits)
  self.modes.add(nonempty_field(record, "MODE"), limits)
  if date is Some(value) {
    if !(self.first_date is Some(before) && before <= value) {
      self.first_date = Some(value)
    }
    if !(self.last_date is Some(after) && after >= value) {
      self.last_date = Some(value)
    }
  }
}

///|
fn Statistics::summary(self : Statistics) -> Summary {
  {
    records: self.records,
    first_date: self.first_date,
    last_date: self.last_date,
    calls: self.calls.tally(),
    bands: self.bands.tally(),
    modes: self.modes.tally(),
  }
}

///|
priv struct Audit {
  limits : AuditLimits
  input : Statistics
  selected : Statistics
  mut header : Array[@model.Field]
  diagnostics : Array[Diagnostic]
  mut omitted_diagnostics : Int64
}

///|
fn Audit::new(limits : AuditLimits) -> Audit raise StreamError {
  if limits.max_keys < 0 ||
    limits.max_diagnostics < 0 ||
    limits.max_key_bytes < 1 {
    raise Configuration("Audit limits are outside their valid ranges")
  }
  {
    limits,
    input: Statistics::new(),
    selected: Statistics::new(),
    header: [],
    diagnostics: [],
    omitted_diagnostics: 0L,
  }
}

///|
fn Audit::diagnose(self : Audit, kind : DiagnosticKind, line : Int32) -> Unit {
  if self.diagnostics.length() < self.limits.max_diagnostics {
    self.diagnostics.push({ kind, record: self.input.records, line, })
  } else {
    self.omitted_diagnostics += 1L
  }
}

///|
fn Audit::observe(
  self : Audit,
  record : Array[@model.Field],
  band : String?,
  selected : Bool,
) -> Unit {
  let mut found_call = false
  let mut date_field = None
  for field in record {
    match field.name {
      "CALL" => found_call = !field.value.is_empty()
      "QSO_DATE" => date_field = Some(field)
      _ => ()
    }
  }
  let date = match date_field {
    Some(field) => Date::parse(field.value)
    None => None
  }
  if !found_call {
    self.diagnose(MissingCall, record[0].line)
  }
  match date_field {
    None => self.diagnose(MissingDate, record[0].line)
    Some(field) if field.value.is_empty() =>
      self.diagnose(MissingDate, field.line)
    Some(field) if date is None => self.diagnose(InvalidDate, field.line)
    _ => ()
  }
  self.input.observe(record, date, band, self.limits)
  if selected {
    self.selected.observe(record, date, band, self.limits)
  }
}

///|
fn Audit::report(self : Audit, bytes_written : Int64) -> Report {
  {
    header: self.header,
    input: self.input.summary(),
    selected: self.selected.summary(),
    diagnostics: self.diagnostics,
    omitted_diagnostics: self.omitted_diagnostics,
    bytes_written,
  }
}
