///|
test "every length bucket boundary" {
  for i, limit in length_limits {
    assert_true(length_code(limit) == i)
    if i > 0 {
      assert_true(length_code(length_limits[i - 1] + 1U) == i)
    }
  }
  let b = TlshBuilder::new()
  b.size = 4224281216U
  assert_true((Ok(b.update(b"x")) catch { e => Err(e) }) is Err(TooLong))
  assert_true(b.length() == 4224281216U)
}

///|
test "exactly half nonempty is rejected, quartile ties stay in lower class" {
  let b = TlshBuilder::new()
  b.size = 200U
  for i in 0..<64 {
    b.counts[i] = 1U
  }
  assert_true((Ok(b.finish()) catch { e => Err(e) }) is Err(LowComplexity(..)))
  b.counts[64] = 1U
  let d = b.finish()
  assert_true(d.to_bytes()[34] == 0x55)
}
