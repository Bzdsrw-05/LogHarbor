///|
/// Limits for a two-log comparison. A positive tolerance allows second-
/// precision starts within that many seconds. Minute starts remain review-only.
pub(all) struct MatchOptions {
  tolerance_seconds : Int32
  max_records : Int32
  max_pair_checks : Int32
} derive(Debug, Eq)

///|
pub extend MatchOptions with Eq::{equal, not_equal}

///|
pub extend MatchOptions with @debug.Debug::{to_repr}

///|
pub fn default_options() -> MatchOptions {
  { tolerance_seconds: 0, max_records: 100000, max_pair_checks: 250000, }
}

///|
pub(all) enum ReconcileError {
  InvalidOptions(String)
  RecordLimit(Int32)
  PairLimit(Int32)
} derive(Debug, Eq)

///|
pub extend ReconcileError with Eq::{equal, not_equal}

///|
pub extend ReconcileError with @debug.Debug::{to_repr}

///|
pub(all) enum InputSide {
  Left
  Right
} derive(Debug, Eq)

///|
pub extend InputSide with Eq::{equal, not_equal}

///|
pub extend InputSide with @debug.Debug::{to_repr}

///|
/// The zero-based position of an original record and its first source line.
pub(all) struct RecordSource {
  side : InputSide
  index : Int32
  line : Int32
} derive(Debug, Eq)

///|
pub extend RecordSource with Eq::{equal, not_equal}

///|
pub extend RecordSource with @debug.Debug::{to_repr}

///|
/// A record may be a valid ADIF record without a usable QSO identity.
pub(all) struct IdentityIssue {
  source : RecordSource
  field : String
  reason : String
} derive(Debug, Eq)

///|
pub extend IdentityIssue with Eq::{equal, not_equal}

///|
pub extend IdentityIssue with @debug.Debug::{to_repr}

///|
pub(all) enum ReviewReason {
  MinutePrecision
  StationUnknown
  SubmodeUnknown
  ApplicationIdentityConflict(String, (String, String), (String, String))
} derive(Debug, Eq)

///|
pub extend ReviewReason with Eq::{equal, not_equal}

///|
pub extend ReviewReason with @debug.Debug::{to_repr}

///|
pub(all) struct Candidate {
  left : Int32
  right : Int32
  gap_seconds : Int32
  review_reasons : Array[ReviewReason]
} derive(Debug, Eq)

///|
pub extend Candidate with Eq::{equal, not_equal}

///|
pub extend Candidate with @debug.Debug::{to_repr}

///|
pub(all) enum GroupKind {
  Exact
  Near
  Review
  Ambiguous
} derive(Debug, Eq)

///|
pub extend GroupKind with Eq::{equal, not_equal}

///|
pub extend GroupKind with @debug.Debug::{to_repr}

///|
/// Each difference carries the original field values and source locations.
pub(all) enum DifferenceKind {
  LeftOnly
  RightOnly
  Equivalent
  Conflict
} derive(Debug, Eq)

///|
pub extend DifferenceKind with Eq::{equal, not_equal}

///|
pub extend DifferenceKind with @debug.Debug::{to_repr}

///|
pub(all) struct FieldDifference {
  name : String
  kind : DifferenceKind
  left : @model.Field?
  right : @model.Field?
} derive(Debug, Eq)

///|
pub extend FieldDifference with Eq::{equal, not_equal}

///|
pub extend FieldDifference with @debug.Debug::{to_repr}

///|
pub(all) struct MatchGroup {
  kind : GroupKind
  left : Array[Int32]
  right : Array[Int32]
  candidates : Array[Candidate]
  differences : Array[FieldDifference]
} derive(Debug, Eq)

///|
pub extend MatchGroup with Eq::{equal, not_equal}

///|
pub extend MatchGroup with @debug.Debug::{to_repr}

///|
/// Every occurrence appears in one group or one unmatched index array.
/// Unmatchable records are also listed by field in identity_issues.
pub(all) struct Report {
  groups : Array[MatchGroup]
  left_only : Array[Int32]
  right_only : Array[Int32]
  identity_issues : Array[IdentityIssue]
  checked_pairs : Int32
} derive(Debug, Eq)

///|
pub extend Report with Eq::{equal, not_equal}

///|
pub extend Report with @debug.Debug::{to_repr}

///|
pub(all) enum MergePolicy {
  PreserveBoth
  PreferLeft
  PreferRight
} derive(Debug, Eq)

///|
pub extend MergePolicy with Eq::{equal, not_equal}

///|
pub extend MergePolicy with @debug.Debug::{to_repr}

///|
/// An output record carries ordered provenance for its input records and
/// for every field it retained. Original line numbers never affect matching.
pub(all) struct FieldProvenance {
  name : String
  sources : Array[RecordSource]
} derive(Debug, Eq)

///|
pub extend FieldProvenance with Eq::{equal, not_equal}

///|
pub extend FieldProvenance with @debug.Debug::{to_repr}

///|
pub(all) struct RecordProvenance {
  sources : Array[RecordSource]
  fields : Array[FieldProvenance]
} derive(Debug, Eq)

///|
pub extend RecordProvenance with Eq::{equal, not_equal}

///|
pub extend RecordProvenance with @debug.Debug::{to_repr}

///|
pub(all) enum DecisionKind {
  Combined
  KeptConflicting
  KeptForReview
  KeptAmbiguous
} derive(Debug, Eq)

///|
pub extend DecisionKind with Eq::{equal, not_equal}

///|
pub extend DecisionKind with @debug.Debug::{to_repr}

///|
pub(all) struct MergeDecision {
  group : Int32
  kind : DecisionKind
  conflicts : Array[String]
} derive(Debug, Eq)

///|
pub extend MergeDecision with Eq::{equal, not_equal}

///|
pub extend MergeDecision with @debug.Debug::{to_repr}

///|
pub(all) struct MergeResult {
  records : Array[Array[@model.Field]]
  provenance : Array[RecordProvenance]
  report : Report
  decisions : Array[MergeDecision]
} derive(Debug, Eq)

///|
pub extend MergeResult with Eq::{equal, not_equal}

///|
pub extend MergeResult with @debug.Debug::{to_repr}
