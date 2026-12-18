///|
test "if_else selects once per block and records only the selected arm" {
  let q = @circuit.QubitId(0U)
  let flip = @circuit.Instruction::new(
    Gate(@gate.Gate::standard(@gate.StandardGate::X)),
    [q],
  )
  let measure = @circuit.measure([q], key="m")
  let condition = @circuit.MeasurementCondition::Nonzero("m")
  let on_false = @circuit.Circuit::from_op([flip])
  let on_true = @circuit.Circuit::from_op([flip, measure, flip])
  let circuit = @circuit.Circuit::from_op([measure])
  circuit.if_else(condition, on_true, on_false)
  circuit.append(measure)
  circuit.if_else(condition, on_true, on_false)
  circuit.append(measure)

  let statevector = @simulator.StateVectorSimulator::new()
  let density_matrix = @simulator.DensityMatrixSimulator::new()
  let samplers = [c => statevector.run(c), c => density_matrix.run(c)]
  for sampler in samplers {
    // The false arm leaves an empty column. The true arm records zero,
    // then finishes its final flip even though the condition has changed.
    let result = sampler(circuit)
    assert_eq(result.records.to_array(), [0, -1, 1, 0, 1])
  }
}

///|
test "for_loop carries the state and records measurements across iterations" {
  let q = @circuit.QubitId(0U)
  let body = @circuit.Circuit::from_op([
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::X)),
      [q],
    ),
    @circuit.measure([q]),
  ])
  let circuit = @circuit.Circuit::new([q])
  circuit.for_loop(0, body)
  circuit.for_loop(3, body)
  let statevector = @simulator.StateVectorSimulator::new()
  let density_matrix = @simulator.DensityMatrixSimulator::new()
  let samplers = [c => statevector.run(c), c => density_matrix.run(c)]
  for sampler in samplers {
    assert_eq(sampler(circuit).records.to_array(), [1, 0, 1])
  }
}

///|
test "while_loop retests the measurement and pads unused iterations" {
  let q = @circuit.QubitId(0U)
  let flip = @circuit.Instruction::new(
    Gate(@gate.Gate::standard(@gate.StandardGate::X)),
    [q],
  )
  let measure = @circuit.measure([q], key="m")
  let condition = @circuit.MeasurementCondition::Nonzero("m")
  let body = @circuit.Circuit::from_op([flip, measure])
  let circuit = body.copy()
  circuit.while_loop(condition, body, max_iterations=2)
  circuit.while_loop(condition, body, max_iterations=1)
  circuit.append(measure)
  let statevector = @simulator.StateVectorSimulator::new()
  let density_matrix = @simulator.DensityMatrixSimulator::new()
  let samplers = [c => statevector.run(c), c => density_matrix.run(c)]
  for sampler in samplers {
    assert_eq(sampler(circuit).records.to_array(), [1, 0, -1, -1, 0])
  }
}

///|
test "while_loop reports a condition still true at the bound" {
  let q = @circuit.QubitId(0U)
  let measure = @circuit.measure([q], key="m")
  let circuit = @circuit.Circuit::from_op([
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::X)),
      [q],
    ),
    measure,
  ])
  circuit.while_loop(
    @circuit.MeasurementCondition::Nonzero("m"),
    @circuit.Circuit::from_op([measure]),
    max_iterations=1,
  )
  let statevector = @simulator.StateVectorSimulator::new()
  let density_matrix = @simulator.DensityMatrixSimulator::new()
  let samplers = [c => statevector.run(c), c => density_matrix.run(c)]
  for sampler in samplers {
    let result = Ok(sampler(circuit)) catch { err => Err(err) }
    assert_true(result is Err(@states.StateError::IterationLimit(1)))
  }
}

///|
test "a break inside a box reaches the enclosing loop and pads skipped measurements" {
  let q = @circuit.QubitId(0U)
  let measure = @circuit.measure([q])
  let stop = @circuit.Instruction::new(ControlFlow(Break), [])
  let body = @circuit.Circuit::from_op([measure, stop, measure])
  let loop_body = @circuit.Circuit::new([])
  loop_body.box(body)
  let circuit = @circuit.Circuit::new([q])
  circuit.for_loop(2, loop_body)
  circuit.append(measure)
  let expected = [0, -1, -1, -1, 0]
  assert_eq(
    @simulator.StateVectorSimulator::new().run(circuit).records.to_array(),
    expected,
  )
  assert_eq(
    @simulator.DensityMatrixSimulator::new().run(circuit).records.to_array(),
    expected,
  )
}

///|
test "switch selects once even when its case overwrites the measurement" {
  let q = @circuit.QubitId(0U)
  let flip = @circuit.Instruction::new(Gate(@gate.Gate::standard(X)), [q])
  let m = @circuit.measure([q])
  let target = @circuit.IntExpr::Measurement("m")
  let circuit = @circuit.Circuit::from_op([m])
  let change = @circuit.Circuit::from_op([flip, m])
  let twice = @circuit.Circuit::from_op([m, m])
  circuit.switch(target, [([2, 0], change), ([1], twice)])
  circuit.switch(target, [([0], twice)], default=change)
  circuit.switch(target, [([1], change)])
  circuit.append(m)
  let expected = [0, 1, -1, 0, -1, -1, 0]
  assert_eq(
    @simulator.StateVectorSimulator::new().run(circuit).records.to_array(),
    expected,
  )
  assert_eq(
    @simulator.DensityMatrixSimulator::new().run(circuit).records.to_array(),
    expected,
  )
}

///|
test "switch propagates continue and break to the enclosing loop" {
  let q = @circuit.QubitId(0U)
  let flip = @circuit.Instruction::new(Gate(@gate.Gate::standard(X)), [q])
  let m = @circuit.measure([q])
  let skip = @circuit.Instruction::new(ControlFlow(Continue), [])
  let stop = @circuit.Instruction::new(ControlFlow(Break), [])
  let body = @circuit.Circuit::from_op([flip, m])
  body.switch(@circuit.IntExpr::Measurement("m"), [
    ([1], @circuit.Circuit::from_op([skip, m])),
    ([0], @circuit.Circuit::from_op([m, stop])),
  ])
  body.append(m)
  let circuit = @circuit.Circuit::new([q])
  circuit.for_loop(3, body)
  circuit.append(m)
  let result = @simulator.StateVectorSimulator::new().run(circuit)
  assert_eq(result.records.to_array(), [1, -1, -1, 0, 0, -1, -1, -1, -1, 0])
}
