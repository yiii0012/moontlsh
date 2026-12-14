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
