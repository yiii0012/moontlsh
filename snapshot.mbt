///|
/// Do not trust serialized pruning radii. Rebuild them from validated digests.
#derive(ToJson, FromJson)
priv struct Snapshot {
  format : String
  no_length : Bool
  entries : Array[(String, String)]
}

///|
/// Versioned JSON in input order. No file contents are retained.
pub fn VpTree::snapshot(self : VpTree) -> String {
  let data : Snapshot = {
    format: "moontlsh/v1",
    no_length: self.ignore_length,
    entries: self.items.map(e => (e.label, e.digest.to_hex())),
  }
  @json.to_json(data).stringify()
}

///|
/// Accept a single leading BOM from UTF-8 text editors. Reject invalid
/// digests, mixed profiles, duplicate JSON keys and unknown versions.
pub fn VpTree::restore(text : StringView) -> VpTree raise TlshError {
  let json = text.strip_prefix("\u{FEFF}").unwrap_or(text)
  let data : Snapshot = @json.from_json(
    @json.parse(json, reject_duplicate_keys=true),
  ) catch {
    _ => raise InvalidSnapshot
  }
  if data.format != "moontlsh/v1" {
    raise InvalidSnapshot
  }
  let entries = data.entries.map(p => {
    let (label, hex) = p
    let digest = Digest::parse(hex) catch { _ => raise InvalidSnapshot }
    Entry::{ label, digest, }
  })
  VpTree::new(entries, no_length=data.no_length) catch {
    _ => raise InvalidSnapshot
  }
}
