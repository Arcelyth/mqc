///|
test "select keeps sliced dimensions and writes through a reversed column" {
  let span : SourceRange = { start: 0, end: 1, }
  let matrix = ArrayRef::new(Int(None), [3, 2], @builder.Budget::new(6), span)
  let column = matrix.select(
    [Range(None, -1, None, span), Single(-1, span)],
    span,
  )
  assert_eq(column.shape, [3])
  column.select([Single(0, span)], span).write(Integer(7N, Int(None)), span)
  let cell = matrix.select([Single(2, span), Single(1, span)], span)
  assert_true(cell.read(span) is Integer(n, _) && n == 7N)
}
