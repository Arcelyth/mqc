///|
test "register merge compares the name and ordered wires" {
  let empty = @circuit.RegisterData::new()
  let left = empty.add("pair", [1, 2])
  let right = left.add("pair", [2, 1]).add("alias", [1, 2])
  assert_eq(left.merge(right).iter().collect(), [
    ("pair", [1, 2]),
    ("pair", [2, 1]),
    ("alias", [1, 2]),
  ])
  assert_eq(left.iter().collect(), [("pair", [1, 2])])
  assert_true(left.merge(empty) == left)
  assert_true(empty.merge(right) == right)
}
