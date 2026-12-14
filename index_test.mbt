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
          let within = tree.within(query, threshold)
          assert_true(
            within.map(h => (h.score, h.index)) ==
            expected.filter(p => p.0 <= threshold),
          )
        }
      }
    }
  }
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
