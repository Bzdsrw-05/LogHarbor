///|
/// A temporary destination owned by the caller. Commit must publish the
/// staged content atomically. Rollback must discard the stage and must not
/// throw, so it cannot hide the error that aborted the operation.
pub(all) struct Stage {
  append : (String) -> Unit raise
  commit : () -> Unit raise
  rollback : () -> Unit
}

///|
priv struct Writer {
  stage : Stage
  max_bytes : Int64
  mut written : Int64
}

///|
fn Writer::append(self : Writer, text : String) -> Unit raise {
  let bytes = text.length().to_int64()
  if bytes > self.max_bytes - self.written {
    raise OutputLimit
  }
  (self.stage.append)(text)
  self.written += bytes
}

///|
priv struct Pipeline {
  decoder : @adi.Decoder
  selection : Selection
  audit : Audit
  writer : Writer?
  mut sink_error : Error?
}

///|
fn Pipeline::new(
  codec_limits : @adi.Limits,
  audit_limits : AuditLimits,
  selection : Selection,
  writer : Writer?,
) -> Pipeline raise {
  {
    decoder: @adi.Decoder::new(limits=codec_limits),
    selection,
    audit: Audit::new(audit_limits),
    writer,
    sink_error: None,
  }
}

///|
fn Pipeline::process_event(self : Pipeline, event : @adi.Event) -> Unit raise {
  match event {
    @adi.Header(header) => {
      self.audit.header = header
      if self.writer is Some(writer) {
        writer.append(@adi.write_header(header))
      }
    }
    @adi.Record(record) => {
      let band = record_band(record)
      let selected = self.selection.matches_record(record, band)
      self.audit.observe(record, band, selected)
      if selected && self.writer is Some(writer) {
        writer.append(@adi.write_record(record))
      }
    }
  }
}

///|
fn Pipeline::event(self : Pipeline, event : @adi.Event) -> Unit {
  if self.sink_error is Some(_) {
    return
  }
  self.process_event(event) catch {
    error => self.sink_error = Some(error)
  }
}

///|
fn Pipeline::feed(self : Pipeline, chunk : BytesView) -> Unit raise {
  self.decoder.feed(chunk, event => self.event(event)) catch {
    error =>
      if self.sink_error is Some(first) {
        raise first
      } else {
        raise error
      }
  }
  if self.sink_error is Some(error) {
    raise error
  }
}

///|
fn Pipeline::consume(self : Pipeline, read : () -> Bytes? raise) -> Unit raise {
  while true {
    guard read() is Some(chunk) else {
      self.decoder.finish()
      return
    }
    if chunk.is_empty() {
      raise EmptyChunk
    }
    self.feed(chunk[:])
  }
}

///|
/// Reads until the closure returns None. An empty chunk is rejected so an
/// accidental zero-byte sentinel cannot cause an unbounded polling loop.
pub fn scan_adi(
  read : () -> Bytes? raise,
  selection~ : Selection = Selection::all(),
  codec_limits~ : @adi.Limits = @adi.Limits::standard(),
  audit_limits~ : AuditLimits = AuditLimits::standard(),
) -> Report raise {
  let pipeline = Pipeline::new(codec_limits, audit_limits, selection, None)
  pipeline.consume(read)
  pipeline.audit.report(0L)
}

///|
/// Streams matching records to a caller-managed staged destination. Commits
/// only after successful EOF, nonempty selection and complete output.
pub fn export_adi(
  read : () -> Bytes? raise,
  stage : Stage,
  selection~ : Selection = Selection::all(),
  codec_limits~ : @adi.Limits = @adi.Limits::standard(),
  audit_limits~ : AuditLimits = AuditLimits::standard(),
  max_output_bytes~ : Int64 = 1073741824L,
) -> Report raise {
  errdefer (stage.rollback)()
  if max_output_bytes <= 0L {
    raise Configuration("The output byte limit must be positive")
  }
  let writer = { stage, max_bytes: max_output_bytes, written: 0L, }
  let pipeline = Pipeline::new(
    codec_limits,
    audit_limits,
    selection,
    Some(writer),
  )
  pipeline.consume(read)
  if pipeline.audit.selected.records == 0L {
    raise EmptySelection
  }
  let report = pipeline.audit.report(writer.written)
  (stage.commit)()
  report
}
