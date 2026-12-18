///|
test "decompose rewrites nested bodies without unrolling or consuming gate depth" {
  let q = @circuit.QubitId(0U)
  let x = @circuit.Instruction::new(Gate(@gate.Gate::standard(X)), [q])
  let body = @circuit.Circuit::from_op([x, @circuit.measure([q])])
  let branch = @circuit.Circuit::new([])
  branch.if_else(@circuit.MeasurementCondition::Nonzero("m"), body, body)
  let choice = @circuit.Circuit::new([])
  choice.switch(
    @circuit.IntExpr::Measurement("m"),
    [([0], branch)],
    default=body,
  )
  let loop_body = @circuit.Circuit::new([])
  loop_body.box(choice, duration=Dt(5UL))
  let circuit = @circuit.Circuit::new([])
  circuit.for_loop(3, loop_body)
  let op = circuit.decompose().instructions().next().unwrap()
  assert_eq(op.record_width(), 3)
  guard op.operation() is ControlFlow(ForLoop(loop_)) else {
    fail("expected loop")
  }
  assert_true(loop_.is_uniform())
  assert_eq(loop_.count(), 3)
  guard loop_.body().next().unwrap().operation() is ControlFlow(Box(box)) else {
    fail("expected box")
  }
  assert_true(box.duration() is Some(Dt(5UL)))
  guard box.body().next().unwrap().operation() is ControlFlow(Switch(block)) else {
    fail("expected switch")
  }
  let (_, arm) = block.cases().next().unwrap()
  guard arm.next().unwrap().operation() is ControlFlow(IfElse(branch)) else {
    fail("expected branch")
  }
  for path in [branch.on_true(), branch.on_false(), block.default().unwrap()] {
    assert_eq(path.map(i => i.operation().name()).collect(), ["u", "Measure"])
  }
}
