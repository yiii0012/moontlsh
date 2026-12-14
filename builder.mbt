// TLSH window mappings and quantization adapted from Trend Micro TLSH 4.9.3.
// Copyright 2013 Trend Micro Incorporated. Apache-2.0, see NOTICE.

///|
/// Incremental TLSH encoder. Only four trailing bytes survive an update.
struct TlshBuilder {
  kind : Profile
  counts : FixedArray[UInt32]
  checksum : FixedArray[Int32]
  mut size : UInt32
  mut a : Int32
  mut b : Int32
  mut c : Int32
  mut d : Int32
}

///|
pub fn TlshBuilder::new(profile~ : Profile = Standard) -> TlshBuilder {
  {
    kind: profile,
    counts: FixedArray::make(256, 0U),
    checksum: FixedArray::make(profile.checksum_size(), 0),
    size: 0U,
    a: 0,
    b: 0,
    c: 0,
    d: 0,
  }
}

///|
pub fn TlshBuilder::length(self : TlshBuilder) -> UInt32 {
  self.size
}

///|
/// The salt has already gone through one Pearson lookup.
#inline
fn mapping(seed : Int32, x : Int32, y : Int32, z : Int32) -> Int32 {
  pearson[pearson[pearson[seed ^ x] ^ y] ^ z]
}

///|
/// A length overflow leaves the previous state intact.
pub fn TlshBuilder::update(
  self : TlshBuilder,
  data : BytesView,
) -> Unit raise TlshError {
  if data.length().reinterpret_as_uint() > length_limits[169] - self.size {
    raise TooLong
  }
  let bins = self.counts
  let check = self.checksum
  let mut a = self.a
  let mut b = self.b
  let mut c = self.c
  let mut d = self.d
  let mut seen = self.size
  for byte in data {
    let x = byte.to_int()
    if seen >= 4U {
      check[0] = mapping(1, x, a, check[0])
      if check.length() == 3 {
        check[1] = mapping(pearson[check[0]], x, a, check[1])
        check[2] = mapping(pearson[check[1]], x, a, check[2])
      }
      // Salts 2, 3, 5, 7, 11, 13. Do not fold upper buckets into lower ones.
      bins[mapping(49, x, a, b)] += 1U
      bins[mapping(12, x, a, c)] += 1U
      bins[mapping(178, x, b, c)] += 1U
      bins[mapping(166, x, b, d)] += 1U
      bins[mapping(84, x, a, d)] += 1U
      bins[mapping(230, x, c, d)] += 1U
    }
    d = c
    c = b
    b = a
    a = x
    seen += 1U
  }
  self.a = a
  self.b = b
  self.c = c
  self.d = d
  self.size = seen
}

///|
fn length_code(size : UInt32) -> Int32 {
  let mut lo = 0
  let mut hi = length_limits.length() - 1
  while lo < hi {
    let mid = (lo + hi) / 2
    if size <= length_limits[mid] {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  lo
}

///|
/// Preserve v4's unsigned multiplication and single precision division.
fn ratio(q : UInt32, q3 : UInt32) -> Int32 {
  (Float::from_uint(q * 100U) / Float::from_uint(q3)).to_int() & 15
}

///|
/// Non-destructive. More data can be appended even after an error.
pub fn TlshBuilder::finish(
  self : TlshBuilder,
  conservative~ : Bool = false,
) -> Digest raise TlshError {
  let minimum = if conservative { 256U } else { 50U }
  if self.size < minimum {
    raise TooShort(actual=self.size, minimum~)
  }
  let buckets = self.kind.buckets()
  let sorted = FixedArray::makei(buckets, i => self.counts[i])
  let mut nonzero = 0
  for value in sorted {
    if value != 0U {
      nonzero += 1
    }
  }
  if nonzero <= buckets / 2 {
    raise LowComplexity(nonzero~, buckets~)
  }
  sorted.sort()
  let q1 = sorted[buckets / 4 - 1]
  let q2 = sorted[buckets / 2 - 1]
  let q3 = sorted[3 * buckets / 4 - 1]
  let n = self.checksum.length()
  let total = n + 2 + buckets / 4
  let raw = Bytes::makei(total, i => {
    if i < n {
      swap_nibbles(self.checksum[i]).to_byte()
    } else if i == n {
      swap_nibbles(length_code(self.size)).to_byte()
    } else if i == n + 1 {
      ((ratio(q1, q3) << 4) | ratio(q2, q3)).to_byte()
    } else {
      let offset = (total - 1 - i) * 4
      let mut value = 0
      for j in 0..<4 {
        let v = self.counts[offset + j]
        let code = if v > q3 {
          3
        } else if v > q2 {
          2
        } else if v > q1 {
          1
        } else {
          0
        }
        value = value | (code << (2 * j))
      }
      value.to_byte()
    }
  })
  { raw, kind: self.kind, }
}

///|
/// Compute a digest in one pass over bytes or a view.
pub fn hash(
  data : BytesView,
  profile~ : Profile = Standard,
  conservative~ : Bool = false,
) -> Digest raise TlshError {
  let builder = TlshBuilder::new(profile~)
  builder.update(data)
  builder.finish(conservative~)
}
