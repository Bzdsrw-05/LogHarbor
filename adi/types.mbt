///|
/// Byte offsets are zero-based. Line and column start at one.
pub(all) struct Position {
  offset : Int64
  line : Int32
  column : Int32
} derive(Eq, Debug)

///|
pub extend Position with Eq::{equal, not_equal}

///|
pub extend Position with @debug.Debug::{to_repr}

///|
pub(all) enum ErrorKind {
  InvalidLimit
  LimitExceeded
  NonAscii
  InvalidTag
  InvalidLength
  InvalidType
  InvalidName
  InvalidValue
  DuplicateField
  UnexpectedMarker
  TruncatedTag
  TruncatedValue
  MissingHeaderEnd
  MissingRecordEnd
  MissingRecord
  InvalidState
} derive(Eq, Debug)

///|
pub extend ErrorKind with Eq::{equal, not_equal}

///|
pub extend ErrorKind with @debug.Debug::{to_repr}

///|
pub suberror CodecError {
  Problem(ErrorKind, Position, String)
} derive(Debug)

///|
pub extend CodecError with @debug.Debug::{to_repr}

///|
/// Limits are deployment policy and can be raised for large data sets.
pub(all) struct Limits {
  max_tag_bytes : Int32
  max_field_bytes : Int32
  max_fields_per_section : Int32
  max_section_bytes : Int64
  max_records : Int32
  max_input_bytes : Int64
}

///|
pub fn Limits::standard() -> Limits {
  {
    max_tag_bytes: 4096,
    max_field_bytes: 16777216,
    max_fields_per_section: 4096,
    max_section_bytes: 67108864L,
    max_records: 10000000,
    max_input_bytes: 1073741824L,
  }
}

///|
pub(all) enum Event {
  Header(Array[@model.Field])
  Record(Array[@model.Field])
}

///|
fn start_position() -> Position {
  { offset: 0L, line: 1, column: 1, }
}

///|
fn model_position(field : @model.Field) -> Position {
  { offset: 0L, line: field.line, column: 1, }
}

///|
fn valid_limits(limits : Limits) -> Bool {
  limits.max_tag_bytes >= 3 &&
  limits.max_field_bytes >= 0 &&
  limits.max_fields_per_section > 0 &&
  limits.max_section_bytes > 0L &&
  limits.max_records > 0 &&
  limits.max_input_bytes > 0L
}
