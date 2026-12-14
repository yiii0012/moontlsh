///|
/// Reproducible byte sequences with a nonzero high byte.
fn sample(size : Int32, seed~ : UInt32 = 42U) -> Bytes {
  let mut s = seed
  Bytes::makei(size, _ => {
    s = s * 1664525U + 1013904223U
    (s >> 24).to_byte()
  })
}

///|
/// Derived from trendmicro/tlsh 4.9.3 Testing/exp/*xref.scores_EXP.
test "reference scores in both modes" {
  let a = @moontlsh.Digest::parse(
    "T11FA1B357F78913B236924271569EA6D1FB2C451C33668484552C812D33138B8C73FFCE",
  )
  let b = @moontlsh.Digest::parse(
    "T145D18407A78523B35A030267671FA2C2F725402973629B25545EB43C3356679477F7FC",
  )
  inspect(a.diff(b), content="150")
  inspect(b.diff(a, no_length=true), content="114")
  let x = @moontlsh.Digest::parse(
    "1FEA52A1A31E8321BBB2288525CBB79564F0D440E6B43B4926B77C90CBC02E978F88A48BF757F78913B236924271569EA6D5FB2D455C33668594552C812D33178B8C73FFCE",
  )
  let y = @moontlsh.Digest::parse(
    "4513E4D1A40CE601EFD21E62648F2A9554F0E199E9B01B84213B6BE0DB5E2DA71FA898DFEB07A78123B35A030227671FA2C2F725402973629B25545EB43C3312679477F3FC",
  )
  inspect(x.diff(y), content="219")
  inspect(y.diff(x, no_length=true), content="183")
  assert_true(
    (Ok(x.diff(a)) catch { e => Err(e) }) is Err(@moontlsh.ProfileMismatch),
  )
}

///|
test "profile sizes, binary and hex round trips, every split" {
  let data = sample(259)
  let profiles : Array[@moontlsh.Profile] = [
    Standard,
    Buckets128Checksum3,
    Buckets256Checksum1,
    Long,
  ]
  for i, p in profiles {
    let expected = @moontlsh.hash(data, profile=p)
    assert_true(expected.to_bytes().length() == [35, 37, 67, 69][i])
    assert_true(expected.profile() == p)
    assert_true(@moontlsh.Digest::from_bytes(expected.to_bytes()) == expected)
    assert_true(@moontlsh.Digest::parse(expected.to_hex()) == expected)
    assert_true(
      @moontlsh.Digest::parse(expected.to_hex(legacy=true).to_lower()) ==
      expected,
    )
    for split in 0..<=data.length() {
      let b = @moontlsh.TlshBuilder::new(profile=p)
      b.update(data[:split])
      b.update(b"")
      b.update(data[split:])
      assert_true(b.finish() == expected)
      assert_true(b.length() == 259U)
    }
  }
}

///|
test "minimum length and non-destructive finish" {
  let data = sample(256)
  let b = @moontlsh.TlshBuilder::new()
  b.update(data[:49])
  assert_true(
    (Ok(b.finish()) catch { e => Err(e) }) is Err(@moontlsh.TooShort(..)),
  )
  b.update(data[49:50])
  let early = b.finish()
  assert_true(early == b.finish())
  assert_true(
    (Ok(b.finish(conservative=true)) catch { e => Err(e) })
    is Err(@moontlsh.TooShort(..)),
  )
  for i in 50..<256 {
    b.update(data[i:i + 1])
  }
  assert_true(b.finish(conservative=true) == @moontlsh.hash(data))
  assert_true(early != b.finish())
  assert_true(
    (Ok(@moontlsh.hash(Bytes::make(4096, 0))) catch { e => Err(e) })
    is Err(@moontlsh.LowComplexity(..)),
  )
}

///|
test "malformed digests" {
  for
    s in [
      "",
      "TNULL",
      "T1",
      "T2" + "0".repeat(70),
      "g".repeat(70),
      "0".repeat(72),
    ] {
    assert_true(
      (Ok(@moontlsh.Digest::parse(s)) catch { e => Err(e) })
      is Err(@moontlsh.InvalidDigest),
    )
  }
  assert_true(
    (Ok(@moontlsh.Digest::from_bytes(b"short")) catch { e => Err(e) })
    is Err(@moontlsh.InvalidDigest),
  )
}

///|
test "wrapping header fields and nonlinear digit penalty" {
  let a = @moontlsh.Digest::from_bytes(Bytes::make(35, 0))
  let b = @moontlsh.Digest::from_bytes(b"\x01\xff\xff\x03" + Bytes::make(31, 0))
  inspect(a.diff(b), content="10")
  inspect(a.diff(b, no_length=true), content="9")
  let c = @moontlsh.Digest::from_bytes(b"\x00\x20\x22" + Bytes::make(32, 0))
  inspect(a.diff(c), content="48")
}

///|
test "demo fingerprint is identical on all backends" {
  let data = Bytes::makei(1024, i => ((i * 37 + i / 7) & 255).to_byte())
  let digest = @moontlsh.hash(data)
  inspect(
    digest,
    content="T1A411E2663F0E4698F795A1562240DC2DD55CE12D93C69B1CAA230498F2FB273A7E07AC",
  )
  assert_true(digest.length_code() == 17)
}

///|
test "diagnostics distinguish invalid inputs" {
  let errors : Array[@moontlsh.TlshError] = [
    TooShort(actual=12U, minimum=50U),
    TooLong,
    LowComplexity(nonzero=4, buckets=128),
    InvalidDigest,
    ProfileMismatch,
    InvalidSnapshot,
  ]
  let messages = errors.map(e => "\{e}")
  assert_true(messages[0].contains("12"))
  assert_true(messages[2].contains("4/128"))
  for i, msg in messages {
    assert_false(msg.is_empty())
    for j in 0..<i {
      assert_true(msg != messages[j])
    }
  }
}
