///|
/// Reject special files before opening a user-specified input for reading.
async fn require_regular_file(path : String) -> Unit {
  guard @fs.kind(path) == Regular else {
    fail("expected a regular file: " + path)
  }
}

///|
let snapshot_temp_prefix = ".moontlsh-"

///|
let snapshot_temp_suffix = ".tmp"

///|
fn is_snapshot_temp_name(name : StringView) -> Bool {
  guard name.strip_prefix(snapshot_temp_prefix) is Some(rest) &&
    rest.strip_suffix(snapshot_temp_suffix) is Some(nonce) &&
    nonce.length() == 32 else {
    return false
  }
  try @hex.decode(nonce) catch {
    _ => return false
  } noraise {
    _ => true
  }
}

///|
/// Stage the snapshot on the destination filesystem, then publish it without
/// replacing an existing file, even if one was created during the scan.
async fn write_new_snapshot(path : String, content : String) -> Unit {
  guard @env.rand(16) is Some(nonce) else {
    fail("unable to generate a temporary snapshot name")
  }
  let parent = @path.Path(path).dirname()
  let staging = parent
    .join(
      @path.Path(
        snapshot_temp_prefix + @hex.encode(nonce) + snapshot_temp_suffix,
      ),
    )
    .to_string()
  let file = @fs.open(staging, mode=WriteOnly, create_mode=CreateNew, sync=Data)
  let mut installed = false
  defer (if !installed {
    @fs.remove(staging, allow_missing=true) catch {
      _ => ()
    }
  })
  {
    defer file.close()
    file.text.write(content)
  }
  @fs.rename(staging, path, replace=false)
  installed = true
}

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
      // Ignore in-progress or abandoned snapshot writes during a directory scan.
      if is_snapshot_temp_name(name) {
        continue
      }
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
