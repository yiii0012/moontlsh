///|
/// Deterministic example. All processing stays in memory.
fn main {
  let original = Bytes::makei(1024, i => ((i * 37 + i / 7) & 255).to_byte())
  let edited = original[:510].to_owned() + b"edit" + original[514:].to_owned()
  let builder = @tlsh.TlshBuilder::new()
  try! builder.update(original[:3])
  try! builder.update(original[3:])
  let a = try! builder.finish()
  let b = try! @tlsh.hash(edited)
  println("original \{a}")
  println("edited   \{b}")
  let score = try! a.diff(b)
  println("distance \{score}")
  let tree = try! @tlsh.VpTree::new([
    { label: "original", digest: a, },
    { label: "edited", digest: b, },
  ])
  let restored = try! @tlsh.VpTree::restore(tree.snapshot())
  let hits = try! restored.top_k(b, 2)
  for hit in hits {
    println("\{hit.score}  \{hit.label}")
  }
}
