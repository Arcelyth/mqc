///|
test "state vector run_sweep keeps bindings and errors in input order" {
  let q = @circuit.QubitId(0U)
  let theta = @circuit.Parameter::new("theta")
  let unknown = @circuit.Parameter::new("unknown")
  let gate = @gate.Gate::standard(@gate.StandardGate::RY(theta.expr()))
  let circuit = @circuit.Circuit::from_op([
    @circuit.Instruction::new(Gate(gate), [q]),
    @circuit.measure([q]),
  ])
  let simulator = @simulator.StateVectorSimulator::new(seed=0UL)
  let results = simulator.run_sweep(
    circuit,
    [(theta, 0.0), (unknown, 0.5), (theta, 3.141592653589793)],
    repetitions=2,
  )
  guard results is [Ok(first), Err(_), Ok(last)] else {
    fail("expected two successful bindings around one invalid binding")
  }
  assert_eq(first.records.to_array(), [0, 0])
  assert_eq(last.records.to_array(), [1, 1])
  assert_eq(circuit.parameters(), [theta])
}

///|
test "density matrix run_sweep samples each parameter binding" {
  let q = @circuit.QubitId(0U)
  let theta = @circuit.Parameter::new("theta")
  let pi = 3.141592653589793
  let gate = @gate.Gate::standard(@gate.StandardGate::RY(theta.expr()))
  let circuit = @circuit.Circuit::from_op([
    @circuit.Instruction::new(Gate(gate), [q]),
    @circuit.measure([q]),
  ])
  let simulator = @simulator.DensityMatrixSimulator::new(seed=0UL)
  let results = simulator.run_sweep(
    circuit,
    [Map([(theta, 0.0)]), Map([(theta, pi)])],
    repetitions=2,
  )
  guard results is [Ok(ground), Ok(excited)] else {
    fail("expected two successful trials")
  }
  assert_eq(ground.records.to_array(), [0, 0])
  assert_eq(excited.records.to_array(), [1, 1])
}
