///|
test "rotation instructions preserve their angle and target" {
  let q = @mqc.QubitId(0U)
  let theta = @mqc.Parameter::new("theta")
  let offset = @mqc.Parameter::new("offset")
  let rotations = [
    @mqc.rx(offset.expr(), q),
    @mqc.ry(theta.expr() + offset.expr(), q),
    @mqc.rz(theta.expr(), q),
    @mqc.rx(0, q),
  ]
  let expected : Array[@mqc.StandardGate] = [
    RX(offset.expr()),
    RY(theta.expr() + offset.expr()),
    RZ(theta.expr()),
    RX(0),
  ]
  for i, instruction in rotations {
    guard instruction.gate() is Some(Standard(actual)) else {
      fail("expected a standard gate")
    }
    assert_eq(actual, expected[i])
    assert_eq(instruction.targets(), [q])
  }
}
