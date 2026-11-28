///|
pub(all) enum HeaderAction {
  RenumberedDefinition
  ReusedDefinition
  ReplacedSourceMetadata
} derive(Eq, Debug)

///|
pub(all) struct HeaderChange {
  action : HeaderAction
  side : @reconcile.InputSide
  original : @model.Field
  replacement : @model.Field?
} derive(Debug)

///|
pub suberror LedgerError {
  InvalidHeader(@reconcile.InputSide, Int32, String)
  ConflictingDefinition(String, @model.Field, @model.Field)
  ConflictingApplicationIdentity(String, String, String)
  ReconcileFailed(@reconcile.ReconcileError)
} derive(Debug)

///|
priv struct HeaderPlan {
  fields : Array[@model.Field]
  changes : Array[HeaderChange]
  seen : Map[String, @model.Field]
}

///|
fn add_source_fields(
  plan : HeaderPlan,
  source : Array[@model.Field],
  side : @reconcile.InputSide,
) -> Unit raise LedgerError {
  let local_names : Set[String] = Set([])
  for field in source {
    let name = @model.canonical_name(field.name)
    if local_names.contains(name) {
      raise InvalidHeader(
        side,
        field.line,
        "field is repeated in source header: " + name,
      )
    }
    local_names.add(name)
    if !name.has_prefix("USERDEF") {
      plan.changes.push({
        action: ReplacedSourceMetadata,
        side,
        original: field,
        replacement: None,
      })
      continue
    }
    let user = match field.value.split_once(",") {
      Some((prefix, _)) => @model.canonical_name(prefix.to_owned())
      None => @model.canonical_name(field.value)
    }
    if !@model.valid_extension_name(user) {
      raise InvalidHeader(side, field.line, "invalid USERDEF name")
    }
    match plan.seen.get(user) {
      Some(prior) => {
        let kind_a = prior.type_code.map(@model.canonical_name)
        let kind_b = field.type_code.map(@model.canonical_name)
        let value_a = @model.canonical_name(prior.value)
        let value_b = @model.canonical_name(field.value)
        if kind_a != kind_b || value_a != value_b {
          raise ConflictingDefinition(user, prior, field)
        }
        plan.changes.push({
          action: ReusedDefinition,
          side,
          original: field,
          replacement: Some(prior),
        })
      }
      None => {
        let replacement : @model.Field = {
          ..field,
          name: "USERDEF" + (plan.seen.length() + 1).to_string(),
          line: 0,
        }
        plan.seen[user] = replacement
        plan.fields.push(replacement)
        if replacement.name != name {
          plan.changes.push({
            action: RenumberedDefinition,
            side,
            original: field,
            replacement: Some(replacement),
          })
        }
      }
    }
  }
}

///|
fn generated_field(name : String, value : String) -> @model.Field {
  { name, value, line: 0, type_code: None, }
}

///|
fn plan_header(
  left : Array[@model.Field],
  right : Array[@model.Field],
) -> HeaderPlan raise LedgerError {
  let plan : HeaderPlan = {
    fields: [
      generated_field("ADIF_VER", "3.1.8"),
      generated_field("PROGRAMID", "LogHarbor"),
    ],
    changes: [],
    seen: Map([]),
  }
  add_source_fields(plan, left, Left)
  add_source_fields(plan, right, Right)
  plan
}
