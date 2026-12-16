///|
test "parameter identity is independent of the name" {
  let a = @parameter.Parameter::new("angle")
  let b = @parameter.Parameter::new("angle")
  assert_true(a != b)
  let restored = @parameter.Parameter::new("restored angle", id=a.id())
  assert_eq(restored, a)
}
