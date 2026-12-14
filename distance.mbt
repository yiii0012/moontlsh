// TLSH v4 scoring adapted from Trend Micro TLSH 4.9.3 (Apache-2.0).
// Copyright 2013 Trend Micro Incorporated. See NOTICE.

///|
/// Packed metric (high 16 bits) and official score (low 16 bits).
/// Each of the four 2-bit digits contributes its absolute difference to
/// the metric. TLSH charges six instead of three for opposite extremes.
/// Both sums stay below 65536 even for a 256-bucket digest.
let body_cost : FixedArray[Int32] = FixedArray::makei(65536, pair => {
  let mut cost = 0
  for shift in [0, 2, 4, 6] {
    let d = (((pair >> shift) & 3) - ((pair >> (shift + 8)) & 3)).abs()
    cost += (d << 16) + (if d == 3 { 6 } else { d })
  }
  cost
})

///|
fn circular(a : Int32, b : Int32, period : Int32) -> Int32 {
  let d = (a - b).abs()
  if 2 * d > period {
    period - d
  } else {
    d
  }
}

///|
fn q_penalty(delta : Int32) -> Int32 {
  if delta <= 1 {
    delta
  } else {
    (delta - 1) * 12
  }
}

///|
/// Callers check profile equality first. Return (metric, TLSH score).
fn distances(a : Digest, b : Digest, no_length : Bool) -> (Int32, Int32) {
  let n = a.kind.checksum_size()
  let mut checksum = 0
  for i in 0..<n {
    if a.raw[i] != b.raw[i] {
      checksum = 1
      break
    }
  }
  let l = if no_length {
    0
  } else {
    circular(a.length_code(), b.length_code(), 256)
  }
  let x = a.raw[n + 1].to_int()
  let y = b.raw[n + 1].to_int()
  let q1 = circular(x >> 4, y >> 4, 16)
  let q2 = circular(x & 15, y & 15, 16)
  let mut packed = 0
  for i in (n + 2)..<a.raw.length() {
    packed += body_cost[(a.raw[i].to_int() << 8) | b.raw[i].to_int()]
  }
  let metric = (packed >> 16) + checksum + l + q1 + q2
  let penalty = if l <= 1 { l } else { l * 12 }
  let score = (packed & 65535) +
    checksum +
    penalty +
    q_penalty(q1) +
    q_penalty(q2)
  (metric, score)
}

///|
/// Smaller is closer. Zero need not imply identical input bytes.
pub fn Digest::diff(
  self : Digest,
  other : Digest,
  no_length~ : Bool = false,
) -> Int32 raise TlshError {
  if self.kind != other.kind {
    raise ProfileMismatch
  }
  distances(self, other, no_length).1
}
