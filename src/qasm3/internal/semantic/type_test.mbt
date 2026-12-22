///|
test "numeric promotion and explicit conversion have different precision rules" {
  let small = @semantic.Type::Int(Some(8))
  let large = @semantic.Type::Int(Some(32))
  assert_true(small.can_promote_to(large))
  assert_false(large.can_promote_to(small))
  assert_true(large.can_cast_to(small))
  let real = @semantic.Type::Float(Some(64))
  assert_true(real.can_assign_to(Angle(Some(32))))
  assert_false(real.can_promote_to(large))
  assert_true(real.can_cast_to(large))
  assert_false(real.can_cast_to(Bit(Some(64))))
}

///|
test "bit casts preserve widths and scalar identity" {
  let scalar = @semantic.Type::Bit(None)
  assert_true(scalar != Bit(Some(1)))
  assert_true(scalar.can_assign_to(Bit(Some(1))))
  let bits = @semantic.Type::Bit(Some(8))
  assert_true(bits.can_cast_to(UInt(Some(8))))
  assert_false(bits.can_cast_to(UInt(Some(16))))
  assert_false(bits.can_cast_to(Int(None)))
  assert_false(bits.can_assign_to(Qubit(Some(8))))
}

///|
test "array assignment requires the same shape and element type" {
  let matrix = @semantic.Type::ArrayType(Float(None), [2, 3])
  assert_true(matrix.can_assign_to(ArrayType(Float(None), [2, 3])))
  assert_false(matrix.can_assign_to(ArrayType(Float(None), [3, 2])))
  assert_false(matrix.can_assign_to(ArrayType(Float(Some(32)), [2, 3])))
}
