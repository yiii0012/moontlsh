///|
let usage =
  #|moontlsh COMMAND [OPTIONS] [--] PATH...
  #|  hash FILE|DIR       JSON lines [path, digest]
  #|  diff FILE FILE      TLSH distance
  #|  score HEX HEX       TLSH distance between encoded fingerprints
  #|  compare DIR [DIR]   all unordered pairs or the cross-directory matrix
  #|Options:
  #|  --profile 128:1|128:3|256:1|256:3   default 128:1
  #|  --no-length     omit the length penalty
  #|  --threshold N   inclusive, for compare
  #|  --legacy        omit T1 in hash output

///|
fn natural(value : String) -> Int32 raise {
  let n = @string.parse_int(value)
  guard n >= 0 else { fail("expected a non-negative integer") }
  n
}

///|
async fn run(args : ArrayView[String]) -> Unit {
  guard args is [cmd, .. tail] else {
    println(usage)
    return
  }
  if cmd == "--help" || cmd == "help" {
    println(usage)
    return
  }
  let paths = []
  let mut profile : @tlsh.Profile? = None
  let mut no_length = false
  let mut legacy = false
  let mut threshold = None
  for rest = tail {
    match rest {
      [] => break
      ["--", .. files] => {
        for file in files {
          paths.push(file)
        }
        break
      }
      ["--no-length", .. xs] => {
        no_length = true
        continue xs
      }
      ["--legacy", .. xs] => {
        legacy = true
        continue xs
      }
      ["--threshold", value, .. xs] => {
        threshold = Some(natural(value))
        continue xs
      }
      ["--profile", value, .. xs] => {
        profile = Some(
          match value {
            "128:1" => Standard
            "128:3" => Buckets128Checksum3
            "256:1" => Buckets256Checksum1
            "256:3" => Long
            _ => fail("invalid profile: " + value)
          },
        )
        continue xs
      }
      [arg, .. xs] => {
        if arg.has_prefix("--") {
          fail("unknown option or missing value: " + arg)
        }
        paths.push(arg)
        continue xs
      }
    }
  }
  if (legacy && cmd != "hash") ||
    (threshold is Some(_) && cmd != "compare") ||
    (no_length && cmd == "hash") ||
    (profile is Some(_) && cmd == "score") {
    fail("option does not apply to " + cmd)
  }
  let profile = profile.unwrap_or(Standard)
  let limit = threshold.unwrap_or(2147483647)
  match (cmd, paths) {
    ("hash", [path]) =>
      for item in collect(path, profile) {
        println(
          @json.to_json((item.label, item.digest.to_hex(legacy~))).stringify(),
        )
      }
    ("score", [a, b]) =>
      println(@tlsh.Digest::parse(a).diff(@tlsh.Digest::parse(b), no_length~))
    ("diff", [a, b]) =>
      println(fingerprint(a, profile).diff(fingerprint(b, profile), no_length~))
    ("compare", [path] | [path, _]) => {
      let entries = collect(path, profile)
      let cross = paths.length() == 2
      let right = if cross { collect(paths[1], profile) } else { entries }
      for i, a in entries {
        let start = if cross { 0 } else { i + 1 }
        for j in start..<right.length() {
          let b = right[j]
          let score = a.digest.diff(b.digest, no_length~)
          if score <= limit {
            println(@json.to_json((a.label, b.label, score)).stringify())
          }
        }
      }
    }
    _ => fail(usage)
  }
}

///|
async fn main {
  run(@env.args()[1:]) catch {
    err => {
      @stdio.stderr.text.write("moontlsh: \{err}\n")
      @env.exit(1)
    }
  }
}
