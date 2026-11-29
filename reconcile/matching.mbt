///|
priv struct IndexedIdentity {
  index : Int32
  identity : Identity
}

///|
priv struct ContactBucket {
  second_starts : Array[IndexedIdentity]
  minute_starts : Array[IndexedIdentity]
}

///|
priv struct MatchGraph {
  edges : Array[Candidate]
  left_edges : Array[Array[Int32]]
  right_edges : Array[Array[Int32]]
  mut checked_pairs : Int32
}

///|
fn validate_options(
  options : MatchOptions,
  left_count : Int32,
  right_count : Int32,
) -> Result[Unit, ReconcileError] {
  if options.tolerance_seconds < 0 || options.tolerance_seconds > 3600 {
    return Err(InvalidOptions("tolerance_seconds must be in 0..3600"))
  }
  if options.max_records <= 0 || options.max_pair_checks <= 0 {
    return Err(InvalidOptions("comparison limits must be positive"))
  }
  if left_count > options.max_records ||
    right_count > options.max_records - left_count {
    return Err(RecordLimit(options.max_records))
  }
  Ok(())
}

///|
fn prepare(
  records : Array[Array[@model.Field]],
  side : InputSide,
  issues : Array[IdentityIssue],
) -> Array[IndexedIdentity] {
  let entries : Array[IndexedIdentity] = []
  for index, record in records {
    match read_identity(record) {
      Ok(identity) => entries.push({ index, identity, })
      Err(issue) =>
        issues.push({
          source: source_of(record, side, index),
          field: issue.field,
          reason: issue.reason,
        })
    }
  }
  entries
}

///|
fn bucket_by_key(
  entries : Array[IndexedIdentity],
) -> Map[MatchKey, ContactBucket] {
  let buckets : Map[MatchKey, ContactBucket] = Map([])
  for entry in entries {
    let key = entry.identity.key
    let bucket = match buckets.get(key) {
      Some(bucket) => bucket
      None => {
        let bucket = { second_starts: [], minute_starts: [], }
        buckets[key] = bucket
        bucket
      }
    }
    if entry.identity.time.has_seconds {
      bucket.second_starts.push(entry)
    } else {
      bucket.minute_starts.push(entry)
    }
  }
  for _, bucket in buckets {
    bucket.second_starts.sort_by(compare_start)
    bucket.minute_starts.sort_by(compare_start)
  }
  buckets
}

///|
fn compare_start(left : IndexedIdentity, right : IndexedIdentity) -> Int32 {
  let order = left.identity.time.start.compare(right.identity.time.start)
  if order == 0 {
    left.index.compare(right.index)
  } else {
    order
  }
}

///|
fn lower_bound(bucket : Array[IndexedIdentity], earliest : Int64) -> Int32 {
  let mut first = 0
  let mut last = bucket.length()
  while first < last {
    let middle = first + (last - first) / 2
    if bucket[middle].identity.time.start < earliest {
      first = middle + 1
    } else {
      last = middle
    }
  }
  first
}

///|
fn time_gap(left : ContactTime, right : ContactTime) -> Int64 {
  if left.end() < right.start {
    right.start - left.end()
  } else if right.end() < left.start {
    left.start - right.end()
  } else {
    0L
  }
}

///|
fn option_disagrees(left : String?, right : String?) -> Bool {
  match (left, right) {
    (Some(left_entry), Some(incoming)) => left_entry != incoming
    _ => false
  }
}

///|
fn propose(
  left_entry : IndexedIdentity,
  incoming : IndexedIdentity,
  tolerance : Int64,
) -> Candidate? {
  let left = left_entry.identity
  let right = incoming.identity
  if option_disagrees(left.station, right.station) ||
    option_disagrees(left.submode, right.submode) {
    return None
  }
  let gap = time_gap(left.time, right.time)
  if gap > tolerance {
    return None
  }
  let review_reasons : Array[ReviewReason] = []
  if !left.time.has_seconds || !right.time.has_seconds {
    review_reasons.push(MinutePrecision)
  }
  if (left.station is None) != (right.station is None) {
    review_reasons.push(StationUnknown)
  }
  if (left.submode is None) != (right.submode is None) {
    review_reasons.push(SubmodeUnknown)
  }
  Some({
    left: left_entry.index,
    right: incoming.index,
    gap_seconds: gap.to_int(),
    review_reasons,
  })
}

///|
fn MatchGraph::new(left_count : Int32, right_count : Int32) -> MatchGraph {
  {
    edges: [],
    left_edges: Array::makei(left_count, _ => []),
    right_edges: Array::makei(right_count, _ => []),
    checked_pairs: 0,
  }
}

///|
fn MatchGraph::add(self : MatchGraph, candidate : Candidate) -> Unit {
  let edge = self.edges.length()
  self.edges.push(candidate)
  self.left_edges[candidate.left].push(edge)
  self.right_edges[candidate.right].push(edge)
}

///|
fn MatchGraph::scan(
  self : MatchGraph,
  left_entry : IndexedIdentity,
  bucket : Array[IndexedIdentity],
  uncertainty : Int64,
  options : MatchOptions,
) -> Result[Unit, ReconcileError] {
  let tolerance = options.tolerance_seconds.to_int64()
  let time = left_entry.identity.time
  let begin = lower_bound(bucket, time.start - tolerance - uncertainty)
  let end = time.end() + tolerance
  for position = begin; position < bucket.length(); position = position + 1 {
    let incoming = bucket[position]
    if incoming.identity.time.start > end {
      break
    }
    if self.checked_pairs == options.max_pair_checks {
      return Err(PairLimit(options.max_pair_checks))
    }
    self.checked_pairs = self.checked_pairs + 1
    match propose(left_entry, incoming, tolerance) {
      Some(candidate) => self.add(candidate)
      None => ()
    }
  }
  Ok(())
}

///|
fn build_graph(
  left : Array[IndexedIdentity],
  right : Array[IndexedIdentity],
  left_count : Int32,
  right_count : Int32,
  options : MatchOptions,
) -> Result[MatchGraph, ReconcileError] {
  let graph = MatchGraph::new(left_count, right_count)
  let buckets = bucket_by_key(right)
  for left_entry in left {
    match buckets.get(left_entry.identity.key) {
      None => ()
      Some(bucket) => {
        match graph.scan(left_entry, bucket.second_starts, 0L, options) {
          Err(error) => return Err(error)
          Ok(_) => ()
        }
        // A minute start can precede the lower bound by up to 59 seconds.
        match graph.scan(left_entry, bucket.minute_starts, 59L, options) {
          Err(error) => return Err(error)
          Ok(_) => ()
        }
      }
    }
  }
  Ok(graph)
}

///|
fn collect_component(
  graph : MatchGraph,
  start : Int32,
  seen_left : Array[Bool],
  seen_right : Array[Bool],
) -> (Array[Int32], Array[Int32], Array[Candidate]) {
  let left = [start]
  let right : Array[Int32] = []
  let edges : Array[Int32] = []
  let mut left_cursor = 0
  let mut right_cursor = 0
  seen_left[start] = true
  while left_cursor < left.length() || right_cursor < right.length() {
    while left_cursor < left.length() {
      let source = left[left_cursor]
      left_cursor = left_cursor + 1
      for edge in graph.left_edges[source] {
        edges.push(edge)
        let target = graph.edges[edge].right
        if !seen_right[target] {
          seen_right[target] = true
          right.push(target)
        }
      }
    }
    while right_cursor < right.length() {
      let target = right[right_cursor]
      right_cursor = right_cursor + 1
      for edge in graph.right_edges[target] {
        let source = graph.edges[edge].left
        if !seen_left[source] {
          seen_left[source] = true
          left.push(source)
        }
      }
    }
  }
  left.sort()
  right.sort()
  edges.sort()
  (left, right, edges.map(edge => graph.edges[edge]))
}

///|
fn group_kind(candidates : Array[Candidate]) -> GroupKind {
  if candidates.length() > 1 {
    Ambiguous
  } else if !candidates[0].review_reasons.is_empty() {
    Review
  } else if candidates[0].gap_seconds > 0 {
    Near
  } else {
    Exact
  }
}

///|
/// Compare two ordered input logs without changing either. The tolerance is
/// about start times only. Distinct station or submode values never match.
/// Ambiguity is a connected component rather than a greedy one-to-one match.
/// Supply application_name when the input format preserves qualified APP identities.
pub fn analyze(
  left : Array[Array[@model.Field]],
  right : Array[Array[@model.Field]],
  options~ : MatchOptions = default_options(),
  application_name~ : (InputSide, Int32, Int32) -> (String, String)? = (_, _, _) => {
    None
  },
) -> Result[Report, ReconcileError] {
  match validate_options(options, left.length(), right.length()) {
    Err(error) => return Err(error)
    Ok(_) => ()
  }
  let identity_issues : Array[IdentityIssue] = []
  let incoming_left = prepare(left, Left, identity_issues)
  let incoming_right = prepare(right, Right, identity_issues)
  let graph = match
    build_graph(
      incoming_left,
      incoming_right,
      left.length(),
      right.length(),
      options,
    ) {
    Ok(graph) => graph
    Err(error) => return Err(error)
  }
  let seen_left = Array::make(left.length(), false)
  let seen_right = Array::make(right.length(), false)
  let groups : Array[MatchGroup] = []
  let left_only : Array[Int32] = []
  let right_only : Array[Int32] = []
  for index, edges in graph.left_edges {
    if edges.is_empty() {
      left_only.push(index)
    } else if !seen_left[index] {
      let (sources, targets, candidates) = collect_component(
        graph, index, seen_left, seen_right,
      )
      let differences = if candidates.length() == 1 {
        compare_fields(
          left[sources[0]],
          right[targets[0]],
          candidates[0],
          application_name,
        )
      } else {
        []
      }
      groups.push({
        kind: group_kind(candidates),
        left: sources,
        right: targets,
        candidates,
        differences,
      })
    }
  }
  for index, edges in graph.right_edges {
    if edges.is_empty() {
      right_only.push(index)
    }
  }
  Ok({
    groups,
    left_only,
    right_only,
    identity_issues,
    checked_pairs: graph.checked_pairs,
  })
}
