///|
async fn fingerprint(path : String, profile : @tlsh.Profile) -> @tlsh.Digest {
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let builder = @tlsh.TlshBuilder::new(profile~)
  while file.read() is Some(chunk) {
    builder.update(chunk)
  }
  builder.finish()
}

///|
/// Iterate directories explicitly. Never descend into symlinks.
async fn collect(path : String, profile : @tlsh.Profile) -> Array[@tlsh.Entry] {
  if @fs.kind(path) == Regular {
    return [{ label: path, digest: fingerprint(path, profile), }]
  }
  guard @fs.kind(path, follow_symlink=false) == Directory else {
    fail("expected file or directory: " + path)
  }
  let pending = [path]
  let entries = []
  while pending.pop() is Some(dir) {
    for name in @fs.readdir(dir, include_hidden=true) {
      let label = dir + "/" + name
      match @fs.kind(label, follow_symlink=false) {
        Directory => pending.push(label)
        Regular => {
          let digest = fingerprint(label, profile) catch {
            @tlsh.TooShort(..)
            | @tlsh.LowComplexity(..)
            | @tlsh.TooLong as err => {
              @stdio.stderr.text.write("skip \{label}: \{err}\n")
              continue
            }
            e => raise e
          }
          entries.push(@tlsh.Entry::{ label, digest, })
        }
        _ => ()
      }
    }
  }
  entries.sort_by_key(entry => entry.label)
  entries
}
