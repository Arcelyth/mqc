///|
test "RX, RY, and RZ binding parameters" {
  let q = @mqc.QubitId(0U)
  let theta = @mqc.Parameter::new("theta")
  let offset = @mqc.Parameter::new("offset")
  let circuit = @mqc.Circuit::from_op([
    @mqc.rx(offset.expr(), q),
    @mqc.ry(theta.expr() + offset.expr(), q),
    @mqc.rz(theta.expr(), q),
    @mqc.rx(0, q),
  ])

  let before = circuit.instructions().collect()
  assert_true(before[0].gate() is Some(Standard(RX(_))))
  assert_true(before[1].gate() is Some(Standard(RY(_))))
  assert_true(before[2].gate() is Some(Standard(RZ(_))))

  circuit.bind(Map([(offset, 0.25)]))
  assert_eq(circuit.parameters(), [theta])
  circuit.bind(Map([(theta, 0.5)]))
  assert_eq(circuit.parameters(), [])

  let expected : Array[@mqc.StandardGate] = [RX(0.25), RY(0.75), RZ(0.5), RX(0)]
  for (instruction, gate) in circuit.instructions().zip(expected.iter()) {
    guard instruction.gate() is Some(Standard(actual)) else {
      fail("expected a standard gate")
    }
    assert_eq(actual, gate)
    assert_eq(instruction.targets(), [q])
  }
}
