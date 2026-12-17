///|
/// A label need not be unique. Insertion order breaks score ties.
#derive(Eq)
pub(all) struct Entry {
  label : String
  digest : Digest
}

///|
/// Zero-based input position disambiguates repeated labels and fingerprints.
#derive(Eq)
pub(all) struct Hit {
  index : Int32
  label : String
  score : Int32
}

///|
priv enum Node {
  Empty
  Pivot(Int32, Int32, Node, Node)
}

///|
/// Immutable logical index. The selected length mode applies to all queries.
struct VpTree {
  items : Array[Entry]
  root : Node
  ignore_length : Bool
}

///|
/// Split by rank, keeping the tree balanced even if all distances are equal.
/// Inner and outer subtrees are allowed to touch the splitting sphere.
fn build_node(
  items : Array[Entry],
  ids : Array[Int32],
  no_length : Bool,
) -> Node {
  guard ids.pop() is Some(pivot) else { return Empty }
  if ids.is_empty() {
    return Pivot(pivot, 0, Empty, Empty)
  }
  let center = items[pivot].digest
  let ranked = ids.map(i => (distances(center, items[i].digest, no_length).0, i))
  ranked.sort()
  let mid = ranked.length() / 2
  let inner = build_node(
    items,
    ranked[:mid].to_owned().map(p => p.1),
    no_length,
  )
  let outer = build_node(
    items,
    ranked[mid:].to_owned().map(p => p.1),
    no_length,
  )
  Pivot(pivot, ranked[mid].0, inner, outer)
}

///|
/// Build a balanced tree from entries with one common profile.
pub fn VpTree::new(
  entries : ArrayView[Entry],
  no_length~ : Bool = false,
) -> VpTree raise TlshError {
  for entry in entries {
    if entry.digest.kind != entries[0].digest.kind {
      raise ProfileMismatch
    }
  }
  let items = entries.to_owned()
  let ids = Array::makei(items.length(), i => i)
  { items, root: build_node(items, ids, no_length), ignore_length: no_length, }
}

///|
pub fn VpTree::length(self : VpTree) -> Int32 {
  self.items.length()
}

///|
pub fn VpTree::profile(self : VpTree) -> Profile? {
  self.items.get(0).map(e => e.digest.kind)
}

///|
pub fn VpTree::no_length(self : VpTree) -> Bool {
  self.ignore_length
}

///|
/// Find the best k matches, optionally subject to an inclusive score limit.
/// A metric lower bound is used only for pruning. TLSH itself is not a metric.
pub fn VpTree::top_k(
  self : VpTree,
  query : Digest,
  k : Int32,
  threshold~ : Int32 = 2147483647,
) -> Array[Hit] raise TlshError {
  if self.profile() is Some(kind) && query.kind != kind {
    raise ProfileMismatch
  }
  if k <= 0 || threshold < 0 {
    return []
  }
  let best : @priority_queue.PriorityQueue[(Int32, Int32)] = @priority_queue.from_array([],
  )
  let mut radius = threshold
  fn visit(node : Node) -> Unit {
    guard node is Pivot(index, split, inner, outer) else { return }
    let (d, score) = distances(
      query,
      self.items[index].digest,
      self.ignore_length,
    )
    if score <= radius {
      best.push((score, index))
      if best.length() > k {
        ignore(best.pop())
      }
      if best.length() == k {
        radius = best.peek().unwrap().0
      }
    }
    // Reverse triangle inequality bounds the far side. Re-read the radius
    // after visiting the near side as the heap may have tightened it.
    if d < split {
      visit(inner)
      if split - d <= radius {
        visit(outer)
      }
    } else {
      visit(outer)
      if d - split <= radius {
        visit(inner)
      }
    }
  }
  visit(self.root)
  best
  .to_array()
  .rev()
  .map(p => {
    let (score, index) = p
    Hit::{ score, index, label: self.items[index].label, }
  })
}

///|
/// All matches whose score is at most threshold.
pub fn VpTree::within(
  self : VpTree,
  query : Digest,
  threshold : Int32,
) -> Array[Hit] raise TlshError {
  self.top_k(query, self.length(), threshold~)
}

///|
/// Connected components of the inclusive threshold graph, including singletons.
/// Neighbourhoods are expanded on demand instead of storing a distance matrix.
pub fn VpTree::clusters(
  self : VpTree,
  threshold : Int32,
) -> Array[Array[Int32]] {
  if threshold < 0 {
    return Array::makei(self.length(), i => [i])
  }
  let seen = FixedArray::make(self.length(), false)
  let expanded : @hashset.HashSet[Bytes] = @hashset.from_array([])
  let groups = []
  let mut unassigned = self.length()
  for start in 0..<self.length() {
    if seen[start] {
      continue
    }
    let group = [start]
    seen[start] = true
    unassigned -= 1
    let mut pos = 0
    while pos < group.length() && unassigned > 0 {
      let digest = self.items[group[pos]].digest
      pos += 1
      // In a single-profile index, equal fingerprints have equal neighborhoods.
      if expanded.insert_and_check(digest.raw) {
        let neighbors = try! self.within(digest, threshold)
        for hit in neighbors {
          if !seen[hit.index] {
            seen[hit.index] = true
            group.push(hit.index)
            unassigned -= 1
          }
        }
      }
    }
    group.sort()
    groups.push(group)
  }
  groups
}
