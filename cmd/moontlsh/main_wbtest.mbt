///|
test "zero-distance keys ignore only the length field when requested" {
  for (size, length_index) in [(35, 1), (69, 3)] {
    let original = @tlsh.Digest::from_bytes(Bytes::make(size, b'\x00'))
    for offset in 0..<size {
      let changed = @tlsh.Digest::from_bytes(
        Bytes::makei(size, i => if i == offset { b'\x01' } else { b'\x00' }),
      )
      for no_length in [false, true] {
        let keys_match = zero_distance_key(original, no_length) ==
          zero_distance_key(changed, no_length)
        assert_eq(keys_match, original.diff(changed, no_length~) == 0)
        assert_eq(keys_match, no_length && offset == length_index)
      }
    }
  }
}
