///|
let usage =
  #|moontlsh COMMAND [OPTIONS] [--] PATH...
  #|  hash FILE|DIR       JSON lines [path, digest]
  #|  diff FILE FILE      TLSH distance
  #|  score HEX HEX       TLSH distance between encoded fingerprints
  #|  compare DIR [DIR]   all unordered pairs or the cross-directory matrix
  #|  search DIR FILE     JSON lines [score, path], ordered by similarity
  #|  index DIR SNAPSHOT  write a new JSON snapshot
  #|  query SNAPSHOT FILE search with the stored profile and length mode
  #|  query-digest SNAPSHOT HEX search using an encoded TLSH fingerprint
  #|  cluster DIR         connected components, one JSON array per group
  #|Options:
  #|  --profile 128:1|128:3|256:1|256:3   default 128:1
  #|  --no-length     omit the length penalty
  #|  --threshold N   inclusive, required for cluster
  #|  --top K         limit search results (default 10, unlimited with threshold)
  #|  --legacy        omit T1 in hash output

///|
fn natural(value : String) -> Int32 raise {
  let n = @string.parse_int(value)
  guard n >= 0 else { fail("expected a non-negative integer") }
  n
}

///|
/// Within one profile, a zero score requires every compared field to match.
fn zero_distance_key(digest : @tlsh.Digest, no_length : Bool) -> Bytes {
  let raw = digest.to_bytes()
  if !no_length {
    return raw
  }
  let length_index = digest.profile().checksum_size()
  Bytes::makei(raw.length(), i => {
    if i == length_index {
      b'\x00'
    } else {
      raw[i]
    }
  })
}

///|
fn compare_zero(
  left : Array[@tlsh.Entry],
  right : Array[@tlsh.Entry],
  cross : Bool,
  no_length : Bool,
) -> Unit {
  let groups : @hashmap.HashMap[Bytes, Array[Int32]] = @hashmap.from_array([])
  for index, entry in right {
    let key = zero_distance_key(entry.digest, no_length)
    groups.get_or_init(key, () => []).push(index)
  }
  for i, entry in left {
    let start = if cross { 0 } else { i + 1 }
    let key = zero_distance_key(entry.digest, no_length)
    if groups.get(key) is Some(matches) {
      for j in matches {
        if j >= start {
          println(@json.to_json((entry.label, right[j].label, 0)).stringify())
        }
      }
    }
  }
}

///|
async fn run(args : ArrayView[String]) -> Unit {
  guard args is [cmd, .. tail] else {
    println(usage)
    return
  }
  if cmd == "--help" || cmd == "-h" || cmd == "help" {
    println(usage)
    return
  }
  guard cmd
    is ("hash"
    | "diff"
    | "score"
    | "compare"
    | "search"
    | "index"
    | "query"
    | "query-digest"
    | "cluster") else {
    fail("unknown command: " + cmd)
  }
  let paths = []
  let mut profile : @tlsh.Profile? = None
  let mut no_length = false
  let mut legacy = false
  let mut threshold = None
  let mut top = None
  for rest = tail {
    match rest {
      [] => break
      ["--", .. files] => {
        for file in files {
          paths.push(file)
        }
        break
      }
      ["-h" | "--help", ..] => {
        println(usage)
        return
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
      ["--top", value, .. xs] => {
        top = Some(natural(value))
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
  let snapshot_query = cmd == "query" || cmd == "query-digest"
  let search = snapshot_query || cmd == "search"
  if (legacy && cmd != "hash") ||
    (top is Some(_) && !search) ||
    (threshold is Some(_) && !search && cmd != "compare" && cmd != "cluster") ||
    (no_length && (cmd == "hash" || snapshot_query)) ||
    (profile is Some(_) && (cmd == "score" || snapshot_query)) {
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
    ("diff", [a, b]) => {
      require_regular_file(a)
      require_regular_file(b)
      println(fingerprint(a, profile).diff(fingerprint(b, profile), no_length~))
    }
    ("compare", [path] | [path, _]) => {
      let entries = collect(path, profile)
      let cross = paths.length() == 2
      let right = if cross { collect(paths[1], profile) } else { entries }
      if limit == 0 {
        compare_zero(entries, right, cross, no_length)
      } else {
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
    }
    ("index", [path, out]) => {
      if @fs.exists(out) {
        fail("snapshot already exists: " + out)
      }
      let tree = @tlsh.VpTree::new(collect(path, profile), no_length~)
      write_new_snapshot(out, tree.snapshot())
      println(tree.length())
    }
    ("search" | "query" | "query-digest", [path, input]) => {
      if cmd != "query-digest" {
        require_regular_file(input)
      }
      let tree = if snapshot_query {
        require_regular_file(path)
        @tlsh.VpTree::restore(@fs.read_text(path))
      } else {
        @tlsh.VpTree::new(collect(path, profile), no_length~)
      }
      let query = if cmd == "query-digest" {
        @tlsh.Digest::parse(input)
      } else {
        fingerprint(input, tree.profile().unwrap_or(profile))
      }
      let k = top.unwrap_or(
        if threshold is Some(_) {
          tree.length()
        } else {
          10
        },
      )
      for hit in tree.top_k(query, k, threshold=limit) {
        println(@json.to_json((hit.score, hit.label)).stringify())
      }
    }
    ("cluster", [path]) => {
      guard threshold is Some(radius) else {
        fail("cluster requires --threshold N")
      }
      let entries = collect(path, profile)
      let tree = @tlsh.VpTree::new(entries, no_length~)
      for group in tree.clusters(radius) {
        println(@json.to_json(group.map(i => entries[i].label)).stringify())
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
