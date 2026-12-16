///|
test "grouping and counting by key skip unexecuted measurements" {
  let digits = [0, -1, 1, 0, 1]
  let records : MeasurementRecords = {
    digits: @maths.Array3::makei(1, 1, 5, (_, _, col) => digits[col]),
    layouts: [{ "m": [(0, 1), (2, 1), (3, 1), (4, 1)] }],
  }
  assert_true(records.histogram("m") == Map([([0], 2), ([1], 2)]))
  assert_eq(records.for_key("m"), [[[0], [1], [0], [1]]])
}
