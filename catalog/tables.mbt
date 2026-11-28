///|
priv struct FieldSpec {
  kind : String
  type_code : String
  enumeration : String
  minimum : String
  maximum : String
  header : Bool
  import_only : Bool
}

///|
priv struct EnumValue {
  context : String
  import_only : Bool
  deleted : Bool
  starts_on : String
  ends_on : String
  removed_on : String
}

///|
let field_specs : Map[String, FieldSpec] = {
  let output : Map[String, FieldSpec] = Map([])
  for line in official_field_rows.split("\n") {
    let parts = line
      .to_owned()
      .split("\t")
      .map(fn(part) { part.to_owned() })
      .collect()
    match parts {
      [
        name,
        kind,
        type_code,
        enumeration,
        minimum,
        maximum,
        header,
        import_only,
        ".",
      ] =>
        output[name] = {
          kind,
          type_code,
          enumeration,
          minimum,
          maximum,
          header: header == "1",
          import_only: import_only == "1",
        }
      _ => ()
    }
  }
  output
}

///|
let enum_values : Map[(String, String), Array[EnumValue]] = {
  let output : Map[(String, String), Array[EnumValue]] = Map([])
  for line in official_enum_rows.split("\n") {
    let parts = line
      .to_owned()
      .split("\t")
      .map(fn(part) { part.to_owned() })
      .collect()
    match parts {
      [
        name,
        value,
        context,
        import_only,
        deleted,
        starts_on,
        ends_on,
        removed_on,
        ".",
      ] => {
        let item = {
          context,
          import_only: import_only == "1",
          deleted: deleted == "1",
          starts_on,
          ends_on,
          removed_on,
        }
        match output.get((name, value)) {
          Some(existing) => existing.push(item)
          None => output[(name, value)] = [item]
        }
      }
      _ => ()
    }
  }
  output
}

///|
let type_codes : Map[String, String] = {
  let output : Map[String, String] = Map([])
  for line in official_type_rows.split("\n") {
    match
      line.to_owned().split("\t").map(fn(part) { part.to_owned() }).collect() {
      [name, code, "."] => output[code] = name
      _ => ()
    }
  }
  output
}

///|
priv struct BandRange {
  label : String
  minimum : Decimal
  maximum : Decimal
}

///|
let band_ranges : Array[BandRange] = {
  let output : Array[BandRange] = []
  for line in official_band_rows.split("\n") {
    match
      line.to_owned().split("\t").map(fn(part) { part.to_owned() }).collect() {
      [label, minimum, maximum, "."] =>
        match (parse_decimal(minimum), parse_decimal(maximum)) {
          (Some(minimum), Some(maximum)) =>
            output.push({ label, minimum, maximum, })
          _ => ()
        }
      _ => ()
    }
  }
  output
}

///|
/// Match the decimal MHz value to the inclusive bounds of an ADIF 3.1.8 band.
pub fn band_for_frequency(value : String) -> String? {
  match parse_decimal(value) {
    None => None
    Some(frequency) => {
      for band in band_ranges {
        if compare_decimal(frequency, band.minimum) >= 0 &&
          compare_decimal(frequency, band.maximum) <= 0 {
          return Some(band.label)
        }
      }
      None
    }
  }
}

///|
/// Check whether a name is reserved by the ADIF standard, including numbered USERDEF.
pub fn known_field(name : String) -> Bool {
  let key = @model.canonical_name(name)
  field_specs.contains(key) || userdef_ordinal(key) is Some(_)
}

///|
/// Whether an official ADIF field requires the ADX representation.
/// Custom field names are not classified by suffix.
pub fn adx_only_field(name : String) -> Bool {
  match field_specs.get(@model.canonical_name(name)) {
    Some(spec) =>
      spec.kind == "IntlString" || spec.kind == "IntlMultilineString"
    None => false
  }
}
