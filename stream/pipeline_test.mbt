///|
fn chunks(input : Array[Bytes]) -> () -> Bytes? raise {
  let mut index = 0
  () => {
    if index == input.length() {
      None
    } else {
      let result = input[index]
      index += 1
      Some(result)
    }
  }
}

///|
priv suberror TestFailure {
  AppendFailed
  CommitFailed
  ReadFailed
}

///|
priv struct TestSink {
  pending : Array[String]
  published : Array[String]
  fail_append : Bool
  fail_commit : Bool
  mut commits : Int32
  mut rollbacks : Int32
}

///|
fn TestSink::new(
  fail_append~ : Bool = false,
  fail_commit~ : Bool = false,
) -> TestSink {
  {
    pending: [],
    published: [],
    fail_append,
    fail_commit,
    commits: 0,
    rollbacks: 0,
  }
}

///|
fn TestSink::stage(self : TestSink) -> @stream.Stage {
  {
    append: fn(text) raise {
      if self.fail_append {
        raise AppendFailed
      }
      self.pending.push(text)
    },
    commit: fn() raise {
      self.commits += 1
      if self.fail_commit {
        raise CommitFailed
      }
      for text in self.pending {
        self.published.push(text)
      }
      self.pending.clear()
    },
    rollback: fn() {
      self.rollbacks += 1
      self.pending.clear()
    },
  }
}

///|
test "stream observes chunk boundaries, bounded stats and diagnostic positions" {
  let source = chunks([
    b"Log\r\n<PROGRAMID:3>PI", b"L<EOH>\r\n<CALL:3>aa1<BAND:3>20M<MODE:2>CW<QSO_DATE:8>20240229<EOR>\r",
    b"\n<CALL:3>bb2<BAND:3>40M<MODE:3>SSB<QSO_DATE:8>20230229<EOR>\r\n", b"<CALL:3>AA1<MODE:2>CW<QSO_DATE:8>20200301<EOR>\r\n",
    b"<MODE:2>FT<EOR>",
  ])
  let from = @stream.Date::parse("20240101")
  let to = @stream.Date::parse("20241231")
  let selection = @stream.Selection::new([
    [@stream.DateWindow(from, to), @stream.Equals("band", "20m")],
    [@stream.Prefix("call", "bb"), @stream.Missing("name")],
  ])
  let report = @stream.scan_adi(source, selection~, audit_limits={
    max_keys: 1,
    max_diagnostics: 2,
    max_key_bytes: 8,
  })
  assert_eq(report.header[0].value, "PIL")
  assert_eq(report.input.records, 4L)
  assert_eq(report.selected.records, 2L)
  assert_eq(report.bytes_written, 0L)
  assert_eq(report.input.calls.values, [("AA1", 2L)])
  assert_eq(report.input.calls.overflow, 1L)
  assert_eq(report.input.calls.missing, 1L)
  assert_eq(report.input.bands.overflow, 1L)
  assert_eq(report.input.bands.missing, 2L)
  assert_eq(report.input.modes.values, [("CW", 2L)])
  assert_eq(report.input.modes.overflow, 2L)
  assert_eq(report.input.first_date, @stream.Date::parse("20200301"))
  assert_eq(report.input.last_date, @stream.Date::parse("20240229"))
  assert_eq(report.selected.first_date, @stream.Date::parse("20240229"))
  assert_eq(report.selected.last_date, @stream.Date::parse("20240229"))
  assert_eq(report.diagnostics, [
    { kind: @stream.InvalidDate, record: 1L, line: 4, },
    { kind: @stream.MissingCall, record: 3L, line: 6, },
  ])
  assert_eq(report.omitted_diagnostics, 1L)
}

///|
test "selection also works on mixed-case fields assembled by library callers" {
  let selection = @stream.Selection::new([
    [@stream.Present("call"), @stream.Equals("band", "20m")],
  ])
  assert_true(
    selection.includes([
      { name: "Call", value: "ABC", type_code: None, line: 1, },
      { name: "band", value: "20M", type_code: None, line: 1, },
    ]),
  )
}

///|
test "band filtering and tallies infer a missing band from transmit frequency" {
  let data = [
    b"<CALL:5>K1ABC<FREQ:6>14.074<EOR>\n", b"<CALL:5>K1DEF<BAND:3>40m<FREQ:6>14.074<EOR>\n",
    b"<CALL:5>K1GHI<FREQ:3>bad<EOR>",
  ]
  let selection = @stream.Selection::all().with_band("20m")
  let report = @stream.scan_adi(chunks(data), selection~)
  assert_eq(report.input.bands.values, [("20M", 1L), ("40M", 1L)])
  assert_eq(report.input.bands.missing, 1L)
  assert_eq(report.selected.records, 1L)
  assert_eq(report.selected.bands.values, [("20M", 1L)])
  assert_eq(report.diagnostics[0], {
    kind: @stream.MissingDate,
    record: 0L,
    line: 1,
  })
  assert_eq(report.diagnostics[1], {
    kind: @stream.MissingDate,
    record: 1L,
    line: 2,
  })
  let raw_field_filter = @stream.Selection::new([
    [@stream.Equals("BAND", "20m")],
  ])
  assert_eq(
    @stream.scan_adi(chunks(data), selection=raw_field_filter).selected.records,
    0L,
  )
}

///|
test "stream filter writes the header and only selected records at commit" {
  let sink = TestSink::new()
  let selection = @stream.Selection::new([
    [@stream.Equals("MODE", "cw"), @stream.Present("CALL")],
  ])
  let report = @stream.export_adi(
    chunks([
      b"export\r\n<USERDEF1:5:N>POWER<EOH><CALL:3>ABC<MODE:2>CW<POWER:2:N>75<E",
      b"OR><CALL:3>DEF<MODE:3>SSB<EOR>",
    ]),
    sink.stage(),
    selection~,
  )
  assert_eq(sink.commits, 1)
  assert_eq(sink.rollbacks, 0)
  let exported = sink.published.join("")
  assert_eq(report.bytes_written, exported.length().to_int64())
  assert_eq(report.input.records, 2L)
  assert_eq(report.selected.records, 1L)
  let roundtrip = @adi.parse(exported)
  assert_eq(roundtrip.header[0].value, "POWER")
  assert_eq(roundtrip.records[0][0].value, "ABC")
  assert_eq(roundtrip.records[0][2].value, "75")
}

///|
test "a staged complete record is rolled back if EOF truncates a later record" {
  let sink = TestSink::new()
  let mut reads = 0
  let read = fn() raise {
    reads += 1
    match reads {
      1 => Some(b"<CALL:3>ABC<EOR>")
      2 => {
        assert_eq(sink.pending.length(), 1)
        assert_eq(sink.published.length(), 0)
        Some(b"<CALL:4>DEF")
      }
      _ => None
    }
  }
  try {
    ignore(@stream.export_adi(read, sink.stage()))
    fail("Expected the unfinished second record to fail")
  } catch {
    @adi.Problem(kind, position, _) => {
      assert_eq(kind, @adi.TruncatedValue)
      assert_eq(position.offset, 16L)
    }
    error => raise error
  }
  assert_eq(sink.commits, 0)
  assert_eq(sink.rollbacks, 1)
  assert_eq(sink.pending.length(), 0)
  assert_eq(sink.published.length(), 0)
}

///|
test "an empty selection and an exhausted output budget each discard the stage" {
  let data = b"<CALL:3>ABC<EOR>"
  let selection = @stream.Selection::new([[@stream.Equals("CALL", "DEF")]])
  let unmatched = TestSink::new()
  try {
    ignore(@stream.export_adi(chunks([data]), unmatched.stage(), selection~))
    fail("Expected empty selection")
  } catch {
    @stream.EmptySelection => ()
    error => raise error
  }
  assert_eq(unmatched.commits, 0)
  assert_eq(unmatched.rollbacks, 1)
  let too_short = TestSink::new()
  try {
    ignore(
      @stream.export_adi(chunks([data]), too_short.stage(), max_output_bytes=1L),
    )
    fail("Expected exhausted output limit")
  } catch {
    @stream.OutputLimit => ()
    error => raise error
  }
  assert_eq(too_short.commits, 0)
  assert_eq(too_short.rollbacks, 1)
  assert_eq(too_short.published.length(), 0)
}

///|
test "read append and commit exceptions preserve the original error and roll back once" {
  let sink = TestSink::new()
  let mut reads = 0
  let read = fn() raise {
    reads += 1
    if reads == 1 {
      Some(b"<CALL:3>ABC<EOR>")
    } else {
      raise ReadFailed
    }
  }
  try {
    ignore(@stream.export_adi(read, sink.stage()))
    fail("Expected reader error")
  } catch {
    ReadFailed => ()
    error => raise error
  }
  assert_eq(sink.commits, 0)
  assert_eq(sink.rollbacks, 1)
  assert_eq(sink.pending.length(), 0)

  let broken_append = TestSink::new(fail_append=true)
  try {
    ignore(
      @stream.export_adi(
        chunks([b"<CALL:3>ABC<EOR><CALL:->"]),
        broken_append.stage(),
      ),
    )
    fail("Expected append error before a later syntax error")
  } catch {
    AppendFailed => ()
    error => raise error
  }
  assert_eq(broken_append.commits, 0)
  assert_eq(broken_append.rollbacks, 1)

  let broken_commit = TestSink::new(fail_commit=true)
  try {
    ignore(
      @stream.export_adi(chunks([b"<CALL:3>ABC<EOR>"]), broken_commit.stage()),
    )
    fail("Expected commit error")
  } catch {
    CommitFailed => ()
    error => raise error
  }
  assert_eq(broken_commit.commits, 1)
  assert_eq(broken_commit.rollbacks, 1)
  assert_eq(broken_commit.pending.length(), 0)
  assert_eq(broken_commit.published.length(), 0)
}

///|
test "invalid filters limits and empty reader chunks are rejected" {
  let from = @stream.Date::parse("20250101")
  let to = @stream.Date::parse("20240101")
  let conditions = [
    [[]],
    [[@stream.Present("CALL:")]],
    [[@stream.DateWindow(from, to)]],
  ]
  for groups in conditions {
    try {
      ignore(@stream.Selection::new(groups))
      fail("Expected invalid selection configuration")
    } catch {
      @stream.Configuration(_) => ()
      error => raise error
    }
  }
  try {
    ignore(@stream.scan_adi(chunks([b""])))
    fail("Expected empty chunk")
  } catch {
    @stream.EmptyChunk => ()
    error => raise error
  }
  try {
    ignore(
      @stream.scan_adi(chunks([]), audit_limits={
        max_keys: 2,
        max_diagnostics: -1,
        max_key_bytes: 32,
      }),
    )
    fail("Expected invalid audit budget")
  } catch {
    @stream.Configuration(_) => ()
    error => raise error
  }
}
