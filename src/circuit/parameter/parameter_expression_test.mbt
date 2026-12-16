///|
test "expression assignment is simultaneous and uses parameter identity" {
  let a = @parameter.Parameter::new("angle")
  let b = @parameter.Parameter::new("angle")
  let restored = @parameter.Parameter::new("restored angle", id=a.id())
  let expr = a.expr() + b.expr()
  let assigned = expr.assign(
    Map([(restored, b.expr()), (b, @parameter.ParamExpr::constant(2.0))]),
  )
  assert_eq(assigned.parameters(), [b])
  let bound = assigned.assign(Map([(b, @parameter.ParamExpr::constant(3.0))]))
  assert_eq(bound.value(), 5.0)
}
