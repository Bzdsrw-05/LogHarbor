///|
/// Conditions evaluate against a complete record. Names and exact comparisons
/// use ASCII case folding consistently with ADI field-name semantics.
pub(all) enum Condition {
  Present(String)
  Missing(String)
  Equals(String, String)
  Prefix(String, String)
  DateWindow(Date?, Date?)
}

///|
/// OR between groups, AND within a group.
pub struct Selection {
  groups : Array[Array[Condition]]
}

///|
pub fn Selection::all() -> Selection {
  { groups: [], }
}

///|
fn ascii_case_match(actual : String, expected : String, prefix : Bool) -> Bool {
  if actual.length() < expected.length() ||
    (!prefix && actual.length() != expected.length()) {
    return false
  }
  for index = 0; index < expected.length(); index = index + 1 {
    let code = actual[index].to_int()
    let upper = if code >= 97 && code <= 122 { code - 32 } else { code }
    if upper != expected[index].to_int() {
      return false
    }
  }
  true
}

///|
fn nonempty_field(record : Array[@model.Field], name : String) -> String? {
  for field in record {
    if ascii_case_match(field.name, name, false) {
      if field.value.is_empty() {
        return None
      }
      return Some(field.value)
    }
  }
  None
}

///|
fn date_window_valid(from : Date?, to : Date?) -> Bool {
  match (from, to) {
    (Some(start), Some(finish)) =>
      date_valid(start) && date_valid(finish) && start <= finish
    (Some(date), None) | (None, Some(date)) => date_valid(date)
    (None, None) => true
  }
}

///|
fn selection_name(name : String) -> String raise StreamError {
  if !@model.valid_extension_name(name) {
    raise Configuration("A field predicate requires a valid ADI field name")
  }
  @model.canonical_name(name)
}

///|
fn prepare(condition : Condition) -> Condition raise StreamError {
  match condition {
    Present(field) => Present(selection_name(field))
    Missing(field) => Missing(selection_name(field))
    Equals(field, value) =>
      Equals(selection_name(field), @model.canonical_name(value))
    Prefix(field, value) =>
      Prefix(selection_name(field), @model.canonical_name(value))
    DateWindow(from, to) => {
      if !date_window_valid(from, to) {
        raise Configuration(
          "The selection specifies an invalid observation date range",
        )
      }
      DateWindow(from, to)
    }
  }
}

///|
pub fn Selection::new(
  groups : Array[Array[Condition]],
) -> Selection raise StreamError {
  let prepared = []
  for group in groups {
    if group.is_empty() {
      raise Configuration(
        "Each condition group requires at least one predicate",
      )
    }
    let conditions = []
    for condition in group {
      conditions.push(prepare(condition))
    }
    prepared.push(conditions)
  }
  { groups: prepared, }
}

///|
fn include_date(date : Date, from : Date?, to : Date?) -> Bool {
  if from is Some(start) && date < start {
    return false
  }
  if to is Some(finish) && date > finish {
    return false
  }
  true
}

///|
fn matches(condition : Condition, record : Array[@model.Field]) -> Bool {
  match condition {
    Present(field) => nonempty_field(record, field) is Some(_)
    Missing(field) => nonempty_field(record, field) is None
    Equals(field, expected) =>
      nonempty_field(record, field) is Some(actual) &&
      ascii_case_match(actual, expected, false)
    Prefix(field, expected) =>
      nonempty_field(record, field) is Some(actual) &&
      ascii_case_match(actual, expected, true)
    DateWindow(from, to) =>
      nonempty_field(record, "QSO_DATE") is Some(text) &&
      Date::parse(text) is Some(date) &&
      include_date(date, from, to)
  }
}

///|
fn group_matches(
  group : Array[Condition],
  record : Array[@model.Field],
) -> Bool {
  for condition in group {
    if !matches(condition, record) {
      return false
    }
  }
  true
}

///|
/// Evaluate the selection using case-insensitive ADI field names.
pub fn Selection::includes(
  self : Selection,
  record : Array[@model.Field],
) -> Bool {
  if self.groups.is_empty() {
    return true
  }
  for group in self.groups {
    if group_matches(group, record) {
      return true
    }
  }
  false
}
