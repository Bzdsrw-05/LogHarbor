///|
enum Region {
  FirstByte
  HeaderFields
  RecordFields
}

///|
enum Mode {
  Outside
  Specifier
  Value
}

///|
enum DecoderStatus {
  Open
  Processing
  Finished
  Failed
}

///|
/// A decoder emits records synchronously and retains only the current section.
/// After any codec failure the decoder must be discarded.
pub struct Decoder {
  limits : Limits
  tag : Array[Byte]
  value : Array[Byte]
  mut fields : Array[@model.Field]
  names : Map[String, Unit]
  mut intl_names : Set[String]
  mut section_bytes : Int64
  mut records : Int32
  mut status : DecoderStatus
  mut region : Region
  mut mode : Mode
  mut position : Position
  mut tag_position : Position
  mut tag_has_colon : Bool
  mut last_was_cr : Bool
  mut field_name : String
  mut field_type : String?
  mut pending_lf : Bool
  mut multiline : Bool
  mut remaining : Int32
}

///|
pub fn Decoder::new(
  limits~ : Limits = Limits::standard(),
) -> Decoder raise CodecError {
  let origin = start_position()
  if !valid_limits(limits) {
    raise Problem(
      InvalidLimit,
      origin,
      "Decoder limits are outside their valid ranges",
    )
  }
  {
    limits,
    tag: [],
    value: [],
    fields: [],
    names: Map([]),
    intl_names: Set([]),
    section_bytes: 0L,
    records: 0,
    status: Open,
    region: FirstByte,
    mode: Outside,
    position: origin,
    tag_position: origin,
    tag_has_colon: false,
    last_was_cr: false,
    field_name: "",
    field_type: None,
    pending_lf: false,
    multiline: false,
    remaining: 0,
  }
}

///|
fn Decoder::advance(self : Decoder, byte : Byte) -> Unit raise CodecError {
  let p = self.position
  if byte == b'\r' {
    if p.line == 2147483647 {
      raise Problem(LimitExceeded, p, "Source line number is too large")
    }
    self.position = { offset: p.offset + 1L, line: p.line + 1, column: 1, }
  } else if byte == b'\n' {
    if !self.last_was_cr && p.line == 2147483647 {
      raise Problem(LimitExceeded, p, "Source line number is too large")
    }
    let line = if self.last_was_cr { p.line } else { p.line + 1 }
    self.position = { offset: p.offset + 1L, line, column: 1, }
  } else {
    if p.column == 2147483647 {
      raise Problem(LimitExceeded, p, "Source line is too long to address")
    }
    self.position = {
      offset: p.offset + 1L,
      line: p.line,
      column: p.column + 1,
    }
  }
  self.last_was_cr = byte == b'\r'
}

///|
fn Decoder::complete_field(self : Decoder) -> Unit {
  self.fields.push({
    name: self.field_name,
    type_code: self.field_type,
    value: decode_ascii(self.value),
    line: self.tag_position.line,
  })
  self.value.clear()
  self.mode = Outside
}

///|
fn Decoder::take_section(self : Decoder) -> Array[@model.Field] {
  let section = self.fields
  self.fields = []
  self.names.clear()
  self.section_bytes = 0L
  section
}

///|
fn Decoder::begin_field(
  self : Decoder,
  name : String,
  size : Int32,
  field_type : String?,
) -> Unit raise CodecError {
  let p = self.tag_position
  check_standard_field(name, p)
  if self.region is RecordFields && self.intl_names.contains(name) {
    raise Problem(
      InvalidType,
      p,
      "A dormant international USERDEF declaration cannot be used in an ADI record",
    )
  }
  if self.names.contains(name) {
    raise Problem(
      DuplicateField,
      p,
      "The field \{name} occurs twice in the same section",
    )
  }
  if self.fields.length() >= self.limits.max_fields_per_section {
    raise Problem(LimitExceeded, p, "The section contains too many fields")
  }
  let byte_length = self.tag.length().to_int64() + 2L + size.to_int64()
  if byte_length > self.limits.max_section_bytes - self.section_bytes {
    raise Problem(
      LimitExceeded,
      p,
      "Total tagged data in the section exceeds the configured limit",
    )
  }
  self.names[name] = ()
  self.section_bytes += byte_length
  self.field_name = name
  self.field_type = field_type
  self.pending_lf = false
  self.multiline = permits_multiline(field_type)
  self.remaining = size
  self.mode = Value
  if size == 0 {
    self.complete_field()
  }
}

///|
fn Decoder::end_header(
  self : Decoder,
  emit : (Event) -> Unit,
) -> Unit raise CodecError {
  guard self.region is HeaderFields else {
    raise Problem(
      UnexpectedMarker,
      self.tag_position,
      "EOH requires a header that starts before the first data specifier",
    )
  }
  self.intl_names = dormant_intl_names(self.fields)
  self.region = RecordFields
  self.mode = Outside
  emit(Header(self.take_section()))
}

///|
fn Decoder::end_record(
  self : Decoder,
  emit : (Event) -> Unit,
) -> Unit raise CodecError {
  guard self.region is RecordFields else {
    raise Problem(
      MissingHeaderEnd,
      self.tag_position,
      "The header requires EOH before the first record",
    )
  }
  if self.fields.is_empty() {
    raise Problem(
      UnexpectedMarker,
      self.tag_position,
      "EOR requires at least one field",
    )
  }
  if self.records >= self.limits.max_records {
    raise Problem(
      LimitExceeded,
      self.tag_position,
      "The record count exceeds the configured limit",
    )
  }
  self.records += 1
  self.mode = Outside
  emit(Record(self.take_section()))
}

///|
fn Decoder::start_tag(self : Decoder, position : Position) -> Unit {
  self.tag.clear()
  self.tag_position = position
  self.tag_has_colon = false
  self.mode = Specifier
}

///|
fn Decoder::consume_tag(
  self : Decoder,
  byte : Byte,
  position : Position,
  emit : (Event) -> Unit,
) -> Unit raise CodecError {
  if byte == b'>' {
    match
      parse_tag(
        self.tag,
        self.tag_position,
        self.limits,
        self.region is HeaderFields,
      ) {
      HeaderEnd => self.end_header(emit)
      RecordEnd => self.end_record(emit)
      IgnoredText => self.mode = Outside
      Data(name, size, field_type) => self.begin_field(name, size, field_type)
    }
    return
  }
  if !ascii_printable(byte) || byte == b'<' {
    if self.tag_has_colon {
      raise Problem(
        InvalidTag,
        position,
        "Unexpected character inside the data specifier",
      )
    }
    if byte == b'<' {
      self.start_tag(position)
    } else {
      self.mode = Outside
    }
    return
  }
  if self.tag.length() >= self.limits.max_tag_bytes {
    raise Problem(
      LimitExceeded,
      self.tag_position,
      "The data specifier exceeds the configured limit",
    )
  }
  if byte == b':' {
    self.tag_has_colon = true
  }
  self.tag.push(byte)
}

///|
fn Decoder::consume(
  self : Decoder,
  byte : Byte,
  emit : (Event) -> Unit,
) -> Unit raise CodecError {
  let p = self.position
  if p.offset >= self.limits.max_input_bytes {
    raise Problem(
      LimitExceeded,
      p,
      "The input exceeds the configured byte limit",
    )
  }
  if !(ascii_printable(byte) || byte == b'\r' || byte == b'\n' || byte == b'\t') {
    raise Problem(
      NonAscii,
      p,
      "ADI requires printable ASCII or line separators",
    )
  }
  if self.region is FirstByte {
    self.region = if byte == b'<' { RecordFields } else { HeaderFields }
  }
  match self.mode {
    Outside => if byte == b'<' { self.start_tag(p) }
    Specifier => self.consume_tag(byte, p, emit)
    Value => {
      self.pending_lf = value_char(
        byte.to_char(),
        self.pending_lf,
        self.multiline,
        p,
      )
      self.value.push(byte)
      self.remaining -= 1
      if self.remaining == 0 {
        if self.pending_lf {
          raise Problem(
            InvalidValue,
            p,
            "A field value cannot end with an unpaired CR",
          )
        }
        self.complete_field()
      }
    }
  }
  self.advance(byte)
}

///|
/// Chunks can end at any byte boundary, including within a tag or a CRLF pair.
/// Events already delivered remain visible if a later byte produces an error.
pub fn Decoder::feed(
  self : Decoder,
  chunk : BytesView,
  emit : (Event) -> Unit,
) -> Unit raise CodecError {
  self.ensure_open()
  self.status = Processing
  errdefer {
    self.status = Failed
  }
  for byte in chunk {
    self.consume(byte, emit)
  }
  self.status = Open
}

///|
fn Decoder::ensure_open(self : Decoder) -> Unit raise CodecError {
  match self.status {
    Open => ()
    Processing =>
      raise Problem(
        InvalidState,
        self.position,
        "The decoder is already processing a chunk",
      )
    Finished =>
      raise Problem(InvalidState, self.position, "The decoder is finished")
    Failed =>
      raise Problem(
        InvalidState,
        self.position,
        "The decoder is in a failed state",
      )
  }
}

///|
fn Decoder::check_complete(self : Decoder) -> Unit raise CodecError {
  match self.mode {
    Specifier =>
      if self.tag_has_colon {
        raise Problem(
          TruncatedTag,
          self.tag_position,
          "Input ended inside a data specifier",
        )
      }
    Value =>
      raise Problem(
        TruncatedValue,
        self.tag_position,
        "Input ended before the declared field length",
      )
    Outside => ()
  }
  if self.region is HeaderFields {
    raise Problem(MissingHeaderEnd, self.position, "The header is missing EOH")
  }
  if !self.fields.is_empty() {
    raise Problem(
      MissingRecordEnd,
      self.position,
      "The last record is missing EOR",
    )
  }
  if self.records == 0 {
    raise Problem(
      MissingRecord,
      self.position,
      "ADI requires at least one record",
    )
  }
}

///|
/// Checks that EOF ended after a complete record. Calling finish does not
/// generate any events.
pub fn Decoder::finish(self : Decoder) -> Unit raise CodecError {
  self.ensure_open()
  errdefer {
    self.status = Failed
  }
  self.check_complete()
  self.status = Finished
}

///|
pub fn parse_bytes(
  source : BytesView,
  limits~ : Limits = Limits::standard(),
) -> @model.Document raise CodecError {
  let decoder = Decoder::new(limits~)
  let mut header = []
  let records = []
  decoder.feed(source, event => {
    match event {
      Header(fields) => header = fields
      Record(fields) => records.push(fields)
    }
  })
  decoder.finish()
  { header, records, }
}

///|
pub fn parse(text : String) -> @model.Document raise CodecError {
  parse_bytes(@utf8.encode(text[:])[:])
}
