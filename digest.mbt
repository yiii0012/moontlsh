// TLSH v4 wire format adapted from Trend Micro TLSH 4.9.3.
// Copyright 2013 Trend Micro Incorporated. Apache-2.0, see NOTICE.

///|
/// TLSH profiles, identified by effective bucket count and checksum bytes.
#derive(Eq)
pub(all) enum Profile {
  Standard
  Buckets128Checksum3
  Buckets256Checksum1
  Long
}

///|
pub fn Profile::buckets(self : Profile) -> Int32 {
  match self {
    Standard | Buckets128Checksum3 => 128
    Long | Buckets256Checksum1 => 256
  }
}

///|
pub fn Profile::checksum_size(self : Profile) -> Int32 {
  match self {
    Standard | Buckets256Checksum1 => 1
    Long | Buckets128Checksum3 => 3
  }
}

///|
/// Invalid inputs, incompatible profiles and malformed index snapshots.
#derive(Eq)
pub(all) suberror TlshError {
  TooShort(actual~ : UInt32, minimum~ : UInt32)
  TooLong
  LowComplexity(nonzero~ : Int32, buckets~ : Int32)
  InvalidDigest
  ProfileMismatch
  InvalidSnapshot
}

///|
/// Immutable bytes in display order, excluding the ASCII T1 prefix.
#derive(Eq)
struct Digest {
  raw : Bytes
  kind : Profile
}

///|
pub fn Digest::profile(self : Digest) -> Profile {
  self.kind
}

///|
/// Raw bytes are the hex-decoded wire form, including nibble-swapped headers.
pub fn Digest::to_bytes(self : Digest) -> Bytes {
  self.raw
}

///|
/// All four wire sizes are distinct.
pub fn Digest::from_bytes(bytes : BytesView) -> Digest raise TlshError {
  let kind : Profile = match bytes.length() {
    35 => Standard
    37 => Buckets128Checksum3
    67 => Buckets256Checksum1
    69 => Long
    _ => raise InvalidDigest
  }
  { raw: bytes.to_owned(), kind, }
}

///|
/// Parse a T1 digest or an unprefixed legacy digest. Hex is case-insensitive.
pub fn Digest::parse(text : StringView) -> Digest raise TlshError {
  let payload = text.strip_prefix("T1").unwrap_or(text)
  match payload.length() {
    70 | 74 | 134 | 138 => ()
    _ => raise InvalidDigest
  }
  let bytes = @hex.decode(payload) catch { _ => raise InvalidDigest }
  Digest::from_bytes(bytes)
}

///|
/// Uppercase hex. Pass legacy=true to omit T1.
pub fn Digest::to_hex(self : Digest, legacy~ : Bool = false) -> String {
  let hex = @hex.encode(self.raw).to_upper()
  if legacy {
    hex
  } else {
    "T1" + hex
  }
}

///|
pub impl Show for Digest with fn output(self, logger) {
  logger.write_string(self.to_hex())
}

///|
fn swap_nibbles(x : Int32) -> Int32 {
  ((x & 15) << 4) | (x >> 4)
}

///|
/// Encoded length, not the original byte count.
pub fn Digest::length_code(self : Digest) -> Int32 {
  swap_nibbles(self.raw[self.kind.checksum_size()].to_int())
}

///|
pub impl Show for TlshError with fn output(self, logger) {
  match self {
    TooShort(actual~, minimum~) =>
      logger.write_string("need at least \{minimum} bytes, got \{actual}")
    TooLong =>
      logger.write_string("input exceeds TLSH length table (4224281216 bytes)")
    LowComplexity(nonzero~, buckets~) =>
      logger.write_string(
        "low complexity (\{nonzero}/\{buckets} nonempty buckets)",
      )
    InvalidDigest => logger.write_string("invalid TLSH digest")
    ProfileMismatch => logger.write_string("incompatible TLSH profiles")
    InvalidSnapshot =>
      logger.write_string("invalid or unsupported VP-tree snapshot")
  }
}
