///|
#external
type ReadHost

///|
#external
type WriteHost

///|
extern "js" fn read_chunk(host : ReadHost) -> Bytes =
  #| (host) => host.next()

///|
extern "js" fn stage_append(host : WriteHost, text : String) -> Unit =
  #| (host, text) => host.append(text)

///|
extern "js" fn stage_commit(host : WriteHost) -> Unit =
  #| (host) => host.commit()

///|
extern "js" fn stage_rollback(host : WriteHost) -> Unit =
  #| (host) => host.dispose()

///|
fn read_from(host : ReadHost) -> Bytes? {
  let chunk = read_chunk(host)
  if chunk.is_empty() {
    None
  } else {
    Some(chunk)
  }
}

///|
fn filter_date(text : String) -> @stream.Date? raise HostError {
  if text.is_empty() {
    return None
  }
  match @stream.Date::parse(text) {
    Some(date) => Some(date)
    None => raise InvalidArgument("date must be an ADIF UTC date (YYYYMMDD)")
  }
}

///|
fn make_filter(
  from : String,
  through : String,
  prefix : String,
  band : String,
  mode : String,
) -> @stream.Selection raise {
  let conditions : Array[@stream.Condition] = []
  if !from.is_empty() || !through.is_empty() {
    conditions.push(DateWindow(filter_date(from), filter_date(through)))
  }
  if !prefix.is_empty() {
    conditions.push(Prefix("CALL", prefix))
  }
  if !mode.is_empty() {
    conditions.push(Equals("MODE", mode))
  }
  let selection = if conditions.is_empty() {
    @stream.Selection::all()
  } else {
    @stream.Selection::new([conditions])
  }
  if band.is_empty() {
    selection
  } else {
    selection.with_band(band)
  }
}

///|
fn date_json(date : @stream.Date?) -> Json {
  match date {
    None => Json::null()
    Some(day) => { "year": day.year, "month": day.month, "day": day.day }
  }
}

///|
fn tally_json(tally : @stream.Tally) -> Json {
  {
    "values": Json::array(
      tally.values.map(fn(pair) {
        { "value": pair.0, "count": pair.1.to_string() }
      }),
    ),
    "overflow": tally.overflow.to_string(),
    "missing": tally.missing.to_string(),
  }
}

///|
fn stream_summary(summary : @stream.Summary) -> Json {
  {
    "records": summary.records.to_string(),
    "first_date": date_json(summary.first_date),
    "last_date": date_json(summary.last_date),
    "calls": tally_json(summary.calls),
    "bands": tally_json(summary.bands),
    "modes": tally_json(summary.modes),
  }
}

///|
fn stream_report(report : @stream.Report) -> Json {
  {
    "success": true,
    "input": stream_summary(report.input),
    "selected": stream_summary(report.selected),
    "header": fields_as_json(report.header),
    "diagnostics": Json::array(
      report.diagnostics.map(fn(diagnostic) {
        {
          "kind": @debug.to_string(diagnostic.kind),
          "record": diagnostic.record.to_string(),
          "line": diagnostic.line,
        }
      }),
    ),
    "omitted_diagnostics": report.omitted_diagnostics.to_string(),
    "bytes_written": report.bytes_written.to_string(),
  }
}

///|
pub fn scan_chunks(
  host : ReadHost,
  from : String,
  through : String,
  prefix : String,
  band : String,
  mode : String,
) -> String {
  let response : Json = try {
    let selection = make_filter(from, through, prefix, band, mode)
    @stream.scan_adi(() => read_from(host), selection~) |> stream_report
  } catch {
    error => error_json(error)
  }
  response.stringify()
}

///|
pub fn export_chunks(
  host : ReadHost,
  sink : WriteHost,
  from : String,
  through : String,
  prefix : String,
  band : String,
  mode : String,
) -> String {
  let response : Json = try {
    let selection = make_filter(from, through, prefix, band, mode)
    let stage : @stream.Stage = {
      append: text => stage_append(sink, text),
      commit: () => stage_commit(sink),
      rollback: () => stage_rollback(sink),
    }
    @stream.export_adi(() => read_from(host), stage, selection~)
    |> stream_report
  } catch {
    error => error_json(error)
  }
  response.stringify()
}
