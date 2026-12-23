///|
test "index agrees with brute force for both metrics, duplicate labels and ties" {
  for profile in [@moontlsh.Standard, @moontlsh.Long] {
    let entries = Array::makei(96, i => {
      let seed = (i % 73).reinterpret_as_uint()
      let data = sample(200 + i % 73 * 8, seed~)
      @moontlsh.Entry::{
        label: "item-\{i % 11}",
        digest: @moontlsh.hash(data, profile~),
      }
    })
    for no_length in [false, true] {
      let tree = @moontlsh.VpTree::new(entries, no_length~)
      for i in 0..<12 {
        let query = if i < 8 {
          entries[i].digest
        } else {
          @moontlsh.hash(sample(340 + i), profile~)
        }
        let expected = Array::makei(entries.length(), j => {
          (query.diff(entries[j].digest, no_length~), j)
        })
        expected.sort()
        for k in [0, 1, 3, 17, 96, 100] {
          let got = tree.top_k(query, k)
          let n = if k > 96 { 96 } else { k }
          assert_true(
            got.map(h => (h.score, h.index)) == expected[:n].to_owned(),
          )
          for h in got {
            assert_true(h.label == entries[h.index].label)
          }
        }
        for threshold in [-1, 0, expected[10].0, expected[60].0, 4000] {
          let matches = expected.filter(p => p.0 <= threshold)
          let within = tree.within(query, threshold)
          assert_true(within.map(h => (h.score, h.index)) == matches)
          let k = 10
          let bounded = tree.top_k(query, k, threshold~)
          assert_true(
            bounded.map(h => (h.score, h.index)) ==
            matches[:matches.length().min(k)].to_owned(),
          )
        }
      }
    }
  }
}

///|
test "snapshot restores escaped labels, exact matches and length mode" {
  let data = sample(360)
  let d = @moontlsh.hash(data, profile=Long)
  let entries : Array[@moontlsh.Entry] = [
    { label: "文档\n\\\"", digest: d, },
    { label: "dup", digest: d, },
  ]
  let tree = @moontlsh.VpTree::new(entries, no_length=true)
  entries.clear()
  let restored = @moontlsh.VpTree::restore(tree.snapshot())
  assert_true(restored.length() == 2)
  assert_true(restored.no_length())
  assert_true(restored.profile() == Some(Long))
  assert_true(restored.snapshot() == tree.snapshot())
  assert_true(restored.within(d, 0) == tree.within(d, 0))
  assert_true(restored.top_k(d, 1)[0].index == 0)
  let with_bom = @moontlsh.VpTree::restore("\u{FEFF}" + tree.snapshot())
  assert_true(with_bom.snapshot() == tree.snapshot())
  let empty = @moontlsh.VpTree::restore(@moontlsh.VpTree::new([]).snapshot())
  assert_true(empty.top_k(d, 2).is_empty())
  assert_true(empty.clusters(100).is_empty())
}

///|
test "invalid snapshots and mixed profiles" {
  for
    s in [
      "", "[]", "{}", "{\"format\":\"v2\",\"no_length\":true,\"entries\":[]}", "{\"format\":\"moontlsh/v1\",\"no_length\":true,\"entries\":[[\"x\",\"bad\"]]}",
      "{\"format\":\"moontlsh/v1\",\"no_length\":true,\"entries\":[],\"entries\":[]}",
    ] {
    let result = Ok(@moontlsh.VpTree::restore(s)) catch { e => Err(e) }
    assert_true(result is Err(@moontlsh.InvalidSnapshot))
  }
  let a : @moontlsh.Entry = { label: "a", digest: @moontlsh.hash(sample(500)), }
  let b : @moontlsh.Entry = {
    label: "b",
    digest: @moontlsh.hash(sample(500), profile=Long),
  }
  let mixed = "{\"format\":\"moontlsh/v1\",\"no_length\":true,\"entries\":[[\"a\",\"\{a.digest}\"],[\"b\",\"\{b.digest}\"]]}"
  let invalid = Ok(@moontlsh.VpTree::restore(mixed)) catch { e => Err(e) }
  assert_true(invalid is Err(@moontlsh.InvalidSnapshot))
  let result = Ok(@moontlsh.VpTree::new([a, b])) catch { e => Err(e) }
  assert_true(result is Err(@moontlsh.ProfileMismatch))
  let tree = @moontlsh.VpTree::new([a])
  let hits = Ok(tree.within(b.digest, 100)) catch { e => Err(e) }
  assert_true(hits is Err(@moontlsh.ProfileMismatch))
}

///|
test "non-metric length penalty does not hide a neighbor, clusters are transitive" {
  let entries = [0, 1, 2, 10].map(i => {
    let bytes = Bytes::makei(35, j => {
      if j == 1 {
        (i << 4).to_byte()
      } else {
        0
      }
    })
    @moontlsh.Entry::{
      label: i.to_string(),
      digest: @moontlsh.Digest::from_bytes(bytes),
    }
  })
  let tree = @moontlsh.VpTree::new(entries)
  assert_true(entries[0].digest.diff(entries[2].digest) == 24)
  assert_true(tree.within(entries[1].digest, 1).map(h => h.index) == [1, 0, 2])
  assert_true(tree.clusters(1) == [[0, 1, 2], [3]])
  assert_true(
    @moontlsh.VpTree::new(entries, no_length=true).clusters(0) == [[0, 1, 2, 3]],
  )
}

///|
test "clustering preserves duplicate entries, components, and index order" {
  let base = @moontlsh.hash(sample(512)).to_bytes()
  let entries = [0, 10, 1, 0, 2, 11, 4, 10].map(code => {
    let bytes = Bytes::makei(35, i => {
      if i == 1 {
        (code << 4).to_byte()
      } else {
        base[i]
      }
    })
    @moontlsh.Entry::{
      label: code.to_string(),
      digest: @moontlsh.Digest::from_bytes(bytes),
    }
  })
  let tree = @moontlsh.VpTree::new(entries)
  assert_true(tree.clusters(-1) == [[0], [1], [2], [3], [4], [5], [6], [7]])
  assert_true(tree.clusters(0) == [[0, 3], [1, 7], [2], [4], [5], [6]])
  assert_true(tree.clusters(1) == [[0, 2, 3, 4], [1, 5, 7], [6]])
  assert_true(
    @moontlsh.VpTree::new(entries, no_length=true).clusters(0) ==
    [[0, 1, 2, 3, 4, 5, 6, 7]],
  )
}
