///|
/// ADIF compatibility policies differ between ingestion and generation.
pub(all) enum Direction {
  Import
  Export
}

///|
pub(all) enum IssueCode {
  UnknownField
  DuplicateField
  MisplacedField
  InvalidType
  InvalidValue
  InvalidEnumeration
  InvalidContext
  InvalidHistory
  OutsideRange
  ImportOnly
  InvalidDefinition
} derive(Eq, Debug)

///|
pub extend IssueCode with Eq::{equal, not_equal}

///|
pub extend IssueCode with @debug.Debug::{to_repr}

///|
/// A zero-based QSO index, with None identifying the header.
pub(all) struct Issue {
  record : Int32?
  field : String
  line : Int32
  code : IssueCode
  message : String
} derive(Debug)

///|
pub extend Issue with @debug.Debug::{to_repr}

///|
priv struct Evaluation {
  direction : Direction
  issues : Array[Issue]
  user_fields : Map[String, UserDefinition]
  app_types : Map[(String, String), String]
  application_name : ((Int32, Int32) -> (String, String)?)?
}

///|
fn Evaluation::add_issue(
  self : Evaluation,
  record : Int32?,
  field : @model.Field,
  code : IssueCode,
  message : String,
) -> Unit {
  self.issues.push({
    record,
    field: field.name,
    line: field.line,
    code,
    message,
  })
}

///|
fn exporting(direction : Direction) -> Bool {
  direction is Export
}

///|
fn relevant_enum(
  group : String,
  name : String,
  context : String?,
  direction : Direction,
  date~ : String? = None,
) -> IssueCode? {
  let key = if group == "DXCC_Entity_Code" && all_digits(name) {
    normalize_whole(name)
  } else {
    @model.canonical_name(name)
  }
  guard enum_values.get((group, key)) is Some(values) else {
    return Some(InvalidEnumeration)
  }
  let mut context_matched = false
  let mut date_matched = false
  for value in values {
    if context is Some(wanted) &&
      value.context != "" &&
      !value.context
      .split(",")
      .any(fn(allowed) { allowed.to_owned() == wanted }) {
      continue
    }
    context_matched = true
    if date is Some(qso_date) &&
      valid_date(qso_date) &&
      (
        (value.starts_on != "" && qso_date < value.starts_on) ||
        (value.ends_on != "" && qso_date > value.ends_on) ||
        (
          value.deleted &&
          value.removed_on != "" &&
          qso_date >= value.removed_on
        )
      ) {
      continue
    }
    date_matched = true
    if !value.import_only || !exporting(direction) {
      return None
    }
  }
  if !context_matched {
    Some(InvalidContext)
  } else if !date_matched {
    Some(InvalidHistory)
  } else {
    Some(ImportOnly)
  }
}

///|
fn normalized_context(fields : Map[String, String], key : String) -> String? {
  fields
  .get(key)
  .map(fn(value) {
    if all_digits(value) {
      normalize_whole(value)
    } else {
      @model.canonical_name(value)
    }
  })
}

///|
fn valid_credit(value : String, direction : Direction) -> Bool {
  valid_list(value, ",", fn(item) {
    match item.split(":").map(fn(part) { part.to_owned() }).collect() {
      [credit] =>
        relevant_enum("Credit", credit, None, direction) is None ||
        (
          !exporting(direction) &&
          relevant_enum("Award", credit, None, direction) is None
        )
      [credit, media] =>
        relevant_enum("Credit", credit, None, direction) is None &&
        valid_list(media, "&", fn(medium) {
          relevant_enum("QSL_Medium", medium, None, direction) is None
        })
      _ => false
    }
  })
}

///|
fn valid_sponsored_award(value : String) -> Bool {
  valid_list(value, ",", fn(item) {
    let name = @model.canonical_name(item)
    let parts = name.split("_").map(fn(part) { part.to_owned() }).collect()
    if parts.length() < 3 || parts.any(fn(part) { part.is_empty() }) {
      return false
    }
    relevant_enum("Award_Sponsor", parts[0] + "_", None, Import) is None
  })
}

///|
fn Evaluation::check_enumeration(
  self : Evaluation,
  record : Int32?,
  field : @model.Field,
  spec : FieldSpec,
  fields : Map[String, String],
) -> Unit {
  let name = @model.canonical_name(field.name)
  let (group, context) = match spec.enumeration {
    "Submode[MODE]" => ("Submode", normalized_context(fields, "MODE"))
    "Primary_Administrative_Subdivision[DXCC]" =>
      ("Primary_Administrative_Subdivision", normalized_context(fields, "DXCC"))
    "Primary_Administrative_Subdivision[MY_DXCC]" =>
      (
        "Primary_Administrative_Subdivision",
        normalized_context(fields, "MY_DXCC"),
      )
    "Secondary_Administrative_Subdivision[DXCC]" =>
      (
        "Secondary_Administrative_Subdivision",
        normalized_context(fields, "DXCC"),
      )
    "Secondary_Administrative_Subdivision[MY_DXCC]" =>
      (
        "Secondary_Administrative_Subdivision",
        normalized_context(fields, "MY_DXCC"),
      )
    "Region" | "ARRL_Section" =>
      (
        spec.enumeration,
        normalized_context(
          fields,
          if name == "MY_ARRL_SECT" {
            "MY_DXCC"
          } else {
            "DXCC"
          },
        ),
      )
    group => (group, None)
  }
  if group == "Credit,Award" {
    if !valid_credit(field.value, self.direction) {
      self.add_issue(
        record,
        field,
        InvalidEnumeration,
        "Invalid award credit or confirmation medium",
      )
    }
  } else if group == "Sponsored_Award" {
    if !valid_sponsored_award(field.value) {
      self.add_issue(
        record,
        field,
        InvalidEnumeration,
        "Invalid sponsored-award identifier",
      )
    }
  } else if spec.kind == "SecondarySubdivisionList" {
    let counties = field.value
      .split(":")
      .map(fn(part) { part.to_owned() })
      .collect()
    if counties.length() < 2 ||
      !counties.all(fn(county) {
        ["6", "110", "291"].any(fn(entity) {
          relevant_enum(
            "Secondary_Administrative_Subdivision",
            county,
            Some(entity),
            self.direction,
            date=fields.get("QSO_DATE"),
          )
          is None ||
          valid_external_secondary(county, Some(entity))
        })
      }) {
      self.add_issue(
        record,
        field,
        InvalidEnumeration,
        "Expected two or more U.S. county codes",
      )
    }
  } else if spec.kind == "SecondaryAdministrativeSubdivisionListAlt" {
    let entity = normalized_context(
      fields,
      if name == "MY_CNTY_ALT" {
        "MY_DXCC"
      } else {
        "DXCC"
      },
    )
    let groups : Set[String] = Set([])
    for item in field.value.split(";") {
      match
        item.to_owned().split(":").map(fn(part) { part.to_owned() }).collect() {
        [prefix, code] if !code.is_empty() => {
          let key = @model.canonical_name(prefix)
          let issue = relevant_enum(
            "Secondary_Administrative_Subdivision_Alt",
            item.to_owned(),
            entity,
            self.direction,
          )
          if groups.contains(key) || issue is Some(_) {
            self.add_issue(
              record,
              field,
              issue.unwrap_or(InvalidEnumeration),
              "Invalid or repeated locality enumeration",
            )
          }
          groups.add(key)
        }
        _ =>
          self.add_issue(
            record,
            field,
            InvalidEnumeration,
            "Expected locality as enumeration-name:code",
          )
      }
    }
  } else if group != "" && group != "Country" {
    if relevant_enum(
        group,
        field.value,
        context,
        self.direction,
        date=fields.get("QSO_DATE"),
      )
      is Some(code) {
      // Some string fields recommend registered identifiers while allowing custom values.
      if !((name == "SUBMODE" || name == "CONTEST_ID") &&
        code is InvalidEnumeration) &&
        !(group == "Secondary_Administrative_Subdivision" &&
        code is InvalidEnumeration &&
        valid_external_secondary(field.value, context)) {
        self.add_issue(
          record, field, code, "Value does not match its ADIF enumeration or record context",
        )
      }
    }
  }
}

///|
fn Evaluation::check_standard(
  self : Evaluation,
  record : Int32?,
  field : @model.Field,
  spec : FieldSpec,
  fields : Map[String, String],
) -> Unit {
  let name = @model.canonical_name(field.name)
  if field.type_code is Some(code) &&
    @model.canonical_name(code) != spec.type_code {
    self.add_issue(
      record,
      field,
      InvalidType,
      "Data type indicator conflicts with the standard field",
    )
  }
  if spec.import_only && exporting(self.direction) {
    self.add_issue(
      record,
      field,
      ImportOnly,
      "Deprecated field is accepted for import only",
    )
  }
  let value = field.value
  let valid = match name {
    "ADIF_VER" => valid_version(value)
    "CREATED_TIMESTAMP" => valid_timestamp(value)
    "GRIDSQUARE_EXT" | "MY_GRIDSQUARE_EXT" if !exporting(self.direction) &&
      value.length() > 4 => valid_square_extension(value[0:4].to_owned())
    _ => valid_value(spec.kind, name, value)
  }
  if !valid {
    self.add_issue(
      record,
      field,
      InvalidValue,
      "Value does not conform to its ADIF data type",
    )
    return
  }
  let legacy_angles = (name == "ANT_AZ" || name == "ANT_EL") &&
    !exporting(self.direction)
  if !legacy_angles &&
    (spec.minimum != "" || spec.maximum != "") &&
    !within_decimal(value, spec.minimum, spec.maximum) {
    self.add_issue(
      record,
      field,
      OutsideRange,
      "Value is outside its ADIF field limits",
    )
  }
  self.check_enumeration(record, field, spec, fields)
}

///|
fn Evaluation::check_context(
  self : Evaluation,
  record : Int32,
  fields : Array[@model.Field],
  values : Map[String, String],
) -> Unit {
  for field in fields {
    let name = @model.canonical_name(field.name)
    match name {
      "BAND" | "BAND_RX" => {
        let frequency = if name == "BAND" { "FREQ" } else { "FREQ_RX" }
        if values.get(frequency) is Some(raw) &&
          band_for_frequency(raw) is Some(band) &&
          @model.canonical_name(field.value) != band {
          self.add_issue(
            Some(record),
            field,
            InvalidContext,
            "Band and frequency disagree",
          )
        }
      }
      "GRIDSQUARE_EXT" | "MY_GRIDSQUARE_EXT" => {
        let base = if name == "GRIDSQUARE_EXT" {
          "GRIDSQUARE"
        } else {
          "MY_GRIDSQUARE"
        }
        if !(values.get(base) is Some(square) &&
          square.length() == 8 &&
          valid_square(square)) {
          self.add_issue(
            Some(record),
            field,
            InvalidContext,
            "Locator extension requires an eight-character base locator",
          )
        }
      }
      "QSO_DATE_OFF" => {
        if values.get("QSO_DATE") is Some(start) &&
          valid_date(start) &&
          valid_date(field.value) &&
          field.value < start {
          self.add_issue(
            Some(record),
            field,
            InvalidContext,
            "QSO end date precedes its start date",
          )
        }
        if values.get("QSO_DATE") is Some(start) &&
          start == field.value &&
          values.get("TIME_ON") is Some(on) &&
          values.get("TIME_OFF") is Some(off) &&
          valid_time(on) &&
          valid_time(off) &&
          time_precedes(off, on) {
          self.add_issue(
            Some(record),
            field,
            InvalidContext,
            "QSO end time precedes its start on the same day",
          )
        }
      }
      "VUCC_GRIDS" | "MY_VUCC_GRIDS" if valid_value(
          "GridSquareList",
          name,
          field.value,
        ) => {
        let squares = field.value
          .split(",")
          .map(fn(square) { square.to_owned() })
          .collect()
        if !valid_vucc(squares) {
          self.add_issue(
            Some(record),
            field,
            InvalidContext,
            "VUCC locators must share an edge or meet at one four-way corner",
          )
        } else if exporting(self.direction) {
          let locator = if name == "VUCC_GRIDS" {
            "GRIDSQUARE"
          } else {
            "MY_GRIDSQUARE"
          }
          if values.get(locator) is Some(grid) &&
            valid_square(grid) &&
            !locator_matches_set(grid, squares) {
            self.add_issue(
              Some(record),
              field,
              InvalidContext,
              "VUCC locators should agree with the base locator when exported",
            )
          }
        }
      }
      "QSLRDATE" | "DCL_QSLRDATE" | "EQSL_QSLRDATE" | "LOTW_QSLRDATE" =>
        self.check_confirmation_date(record, field, values, receiving=true)
      "QSLSDATE" | "DCL_QSLSDATE" | "EQSL_QSLSDATE" | "LOTW_QSLSDATE" =>
        self.check_confirmation_date(record, field, values, receiving=false)
      _ => ()
    }
  }
}

///|
fn Evaluation::check_confirmation_date(
  self : Evaluation,
  record : Int32,
  field : @model.Field,
  values : Map[String, String],
  receiving~ : Bool,
) -> Unit {
  if !valid_date(field.value) {
    return
  }
  let date_name = @model.canonical_name(field.name)
  let prefix = date_name[:date_name.length() - 8].to_owned()
  let status_name = prefix + (if receiving { "QSL_RCVD" } else { "QSL_SENT" })
  let received_legacy = receiving && !exporting(self.direction)
  let status = values.get(status_name).map(@model.canonical_name).unwrap_or("N")
  if status != "Y" &&
    status != "I" &&
    !(received_legacy && status == "V") &&
    !(!receiving && status == "Q") {
    self.add_issue(
      Some(record),
      field,
      InvalidContext,
      "A QSL date requires a compatible " + status_name + " status",
    )
  }
}

///|
fn time_precedes(left : String, right : String) -> Bool {
  let left = if left.length() == 4 { left + "59" } else { left }
  let right = if right.length() == 4 { right + "00" } else { right }
  left < right
}

///|
fn Evaluation::check_section(
  self : Evaluation,
  record : Int32?,
  fields : Array[@model.Field],
) -> Unit {
  let values : Map[String, String] = Map([])
  let header = record is None
  let applications : Set[(String, String)] = Set([])
  let identities : Array[(String, String)?] = []
  for offset, field in fields {
    let name = @model.canonical_name(field.name)
    let identity = match (record, self.application_name) {
      (Some(index), Some(resolve)) if name.has_prefix("APP_") =>
        resolve(index, offset).map(fn(parts) {
          (@model.canonical_name(parts.0), @model.canonical_name(parts.1))
        })
      _ => None
    }
    identities.push(identity)
    let duplicate = match identity {
      Some(parts) => {
        let repeated = applications.contains(parts)
        applications.add(parts)
        repeated
      }
      None => {
        let key = if userdef_ordinal(name) is Some(ordinal) {
          "USERDEF" + ordinal
        } else {
          name
        }
        let repeated = values.contains(key)
        if !repeated {
          values[key] = field.value
        }
        repeated
      }
    }
    if duplicate {
      self.add_issue(
        record,
        field,
        DuplicateField,
        "Field occurs more than once in this section",
      )
    }
  }
  for offset, field in fields {
    let name = @model.canonical_name(field.name)
    if userdef_ordinal(name) is Some(_) {
      if header {
        self.check_definition(field)
      } else {
        self.add_issue(
          record,
          field,
          MisplacedField,
          "Numbered USERDEF belongs in the header",
        )
      }
    } else if field_specs.get(name) is Some(spec) {
      if spec.header != header || name == "USERDEFN" {
        self.add_issue(
          record,
          field,
          MisplacedField,
          "Standard field is in the wrong ADIF section",
        )
      } else {
        self.check_standard(record, field, spec, values)
      }
    } else if name.has_prefix("APP_") {
      if header {
        self.add_issue(
          record,
          field,
          MisplacedField,
          "Application-defined fields belong in a QSO record",
        )
      } else {
        self.check_app_field(record, field, name, identities[offset])
      }
    } else if !header && self.user_fields.get(name) is Some(definition) {
      self.check_user_field(record, field, definition)
    } else {
      self.add_issue(
        record,
        field,
        UnknownField,
        "Field is neither standard nor declared as an extension",
      )
    }
  }
  if record is Some(index) {
    self.check_context(index, fields, values)
  }
}

///|
/// Check field shapes, official values and selected dependencies across a document.
/// Document values and order are preserved. Results follow input section order.
/// Provide an application-name resolver to preserve ADX's separate names when
/// two application fields would otherwise share the same flattened spelling.
pub fn validate(
  document : @model.Document,
  direction~ : Direction = Import,
  application_name? : (Int32, Int32) -> (String, String)?,
) -> Array[Issue] {
  let evaluation = {
    direction,
    issues: [],
    user_fields: Map([]),
    app_types: Map([]),
    application_name,
  }
  evaluation.check_section(None, document.header)
  for index, record in document.records {
    evaluation.check_section(Some(index), record)
  }
  evaluation.issues
}
