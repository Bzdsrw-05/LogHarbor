///|
priv struct Filter {
  from : @stream.Date?
  through : @stream.Date?
  stations : Set[String]
  call_prefixes : Array[String]
  bands : Set[String]
  modes : Set[String]
}

///|
priv struct Facets {
  date : @stream.Date?
  station : String
  call : String
  band : String
  mode : String
}

///|
fn option_values(
  values : Array[String],
  label : String,
) -> Result[Array[String], CurateError] {
  let canonical = []
  for candidate in values {
    if !@model.valid_extension_name(candidate) {
      return Err(InvalidSelection(label))
    }
    canonical.push(@model.canonical_name(candidate))
  }
  Ok(canonical)
}

///|
fn date_limit(
  value : String?,
  label : String,
) -> Result[@stream.Date?, CurateError] {
  match value {
    None => Ok(None)
    Some(value) =>
      match @stream.Date::parse(value) {
        Some(date) => Ok(Some(date))
        None => Err(InvalidSelection(label))
      }
  }
}

///|
fn Filter::new(selection : Selection) -> Result[Filter, CurateError] {
  let from = match date_limit(selection.date_from, "date_from") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let through = match date_limit(selection.date_through, "date_through") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  if from is Some(start) && through is Some(end) && start > end {
    return Err(InvalidSelection("date_from must be at or before date_through"))
  }
  let stations = match option_values(selection.stations, "stations") {
    Ok(value) => Set(value)
    Err(error) => return Err(error)
  }
  let call_prefixes = match
    option_values(selection.call_prefixes, "call_prefixes") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let bands = match option_values(selection.bands, "bands") {
    Ok(value) => Set(value)
    Err(error) => return Err(error)
  }
  let modes = match option_values(selection.modes, "modes") {
    Ok(value) => Set(value)
    Err(error) => return Err(error)
  }
  Ok({ from, through, stations, call_prefixes, bands, modes, })
}

///|
fn read_facets(record : Array[@model.Field]) -> Facets {
  let mut date = ""
  let mut station = ""
  let mut call = ""
  let mut band = ""
  let mut mode = ""
  let mut frequency = ""
  for field in record {
    match @model.canonical_name(field.name) {
      "QSO_DATE" if date.is_empty() => date = field.value
      "STATION_CALLSIGN" if station.is_empty() =>
        station = @model.canonical_name(field.value)
      "CALL" if call.is_empty() => call = @model.canonical_name(field.value)
      "BAND" if band.is_empty() => band = @model.canonical_name(field.value)
      "MODE" if mode.is_empty() => mode = @model.canonical_name(field.value)
      "FREQ" if frequency.is_empty() => frequency = field.value
      _ => ()
    }
  }
  if band.is_empty() && !frequency.is_empty() {
    band = @catalog.band_for_frequency(frequency).unwrap_or("")
  }
  { date: @stream.Date::parse(date), station, call, band, mode, }
}

///|
fn Filter::matches(self : Filter, facets : Facets) -> Bool {
  if (!self.stations.is_empty() && !self.stations.contains(facets.station)) ||
    (!self.bands.is_empty() && !self.bands.contains(facets.band)) ||
    (!self.modes.is_empty() && !self.modes.contains(facets.mode)) {
    return false
  }
  if !self.call_prefixes.is_empty() &&
    !self.call_prefixes.any(fn(prefix) { facets.call.has_prefix(prefix) }) {
    return false
  }
  if self.from is Some(start) {
    if !(facets.date is Some(date) && date >= start) {
      return false
    }
  }
  if self.through is Some(end) {
    if !(facets.date is Some(date) && date <= end) {
      return false
    }
  }
  true
}

///|
fn group_field(group_by : GroupBy) -> String? {
  match group_by {
    Unpartitioned => None
    Year => Some("QSO_DATE")
    Station => Some("STATION_CALLSIGN")
    Band => Some("BAND")
    Mode => Some("MODE")
  }
}

///|
fn group_key(facets : Facets, group_by : GroupBy) -> String {
  match group_by {
    Unpartitioned => ""
    Year => facets.date.map(fn(date) { date.year.to_string() }).unwrap_or("")
    Station => facets.station
    Band => facets.band
    Mode => facets.mode
  }
}
