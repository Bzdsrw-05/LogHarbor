///|
/// Bounds are inclusive UTC dates in YYYYMMDD form. An empty list leaves its
/// dimension unrestricted. Every nonempty dimension must match.
pub(all) struct Selection {
  date_from : String?
  date_through : String?
  stations : Array[String]
  call_prefixes : Array[String]
  bands : Array[String]
  modes : Array[String]
}

///|
pub fn Selection::all() -> Selection {
  {
    date_from: None,
    date_through: None,
    stations: [],
    call_prefixes: [],
    bands: [],
    modes: [],
  }
}

///|
/// Explicit names apply to both header and record fields. Required USERDEF
/// declarations travel with selected fields unless explicitly denied.
/// ADX-only APP punctuation is accepted for a matching sidecar identity.
/// An APP spelling shared by distinct identities is ambiguous for redaction.
pub(all) struct Redaction {
  allow_fields : Array[String]?
  drop_fields : Array[String]
  drop_unused_definitions : Bool
}

///|
pub fn Redaction::keep_all() -> Redaction {
  { allow_fields: None, drop_fields: [], drop_unused_definitions: false, }
}

///|
pub(all) enum GroupBy {
  Unpartitioned
  Year
  Station
  Band
  Mode
} derive(Eq, Debug)

///|
pub extend GroupBy with Eq::{equal, not_equal}

///|
pub extend GroupBy with @debug.Debug::{to_repr}

///|
pub(all) struct Group {
  key : String
  source_indices : Array[Int32]
} derive(Eq, Debug)

///|
pub extend Group with Eq::{equal, not_equal}

///|
pub extend Group with @debug.Debug::{to_repr}

///|
pub(all) struct Preview {
  input_records : Int32
  selected_records : Int32
  redacted_fields : Array[(String, Int32)]
  groups : Array[Group]
} derive(Eq, Debug)

///|
pub extend Preview with Eq::{equal, not_equal}

///|
pub extend Preview with @debug.Debug::{to_repr}

///|
pub(all) struct Archive {
  file : @adx.AdxFile
  source_indices : Array[Int32]
  preview : Preview
}

///|
pub(all) enum CurateError {
  InvalidSelection(String)
  InvalidFieldName(String)
  InvalidDefinition(String, Int32)
  DefinitionDependency(String, String)
  InvalidApplication(Int32, Int32)
  AmbiguousApplicationName(String)
  EmptyProjectedRecord(Int32)
} derive(Eq, Debug)

///|
pub extend CurateError with Eq::{equal, not_equal}

///|
pub extend CurateError with @debug.Debug::{to_repr}
