///|
test "state-vector simulator samples Bell correlations and returns a collapsed trial" {
  let a = @circuit.QubitId(0U)
  let b = @circuit.QubitId(1U)
  let circuit = @circuit.Circuit::from_op([
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::H)),
      [a],
    ),
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::CX)),
      [a, b],
    ),
    @circuit.measure([a, b]),
  ])
  let simulator = @simulator.StateVectorSimulator::new(seed=67UL)
  let same_seed = @simulator.StateVectorSimulator::new(seed=67UL)
  let samples = simulator.run(circuit, repetitions=100)
  assert_eq(samples.records.shape(), (100, 1, 2))
  // Check whether the random generator produces the same result for the same seed.
  assert_eq(
    samples.records.to_array(),
    same_seed.run(circuit, repetitions=100).records.to_array(),
  )

  let mut zeros = 0
  for shot in 0..<100 {
    let first = samples.records.get(shot, 0, 0).unwrap()
    assert_true(first == 0 || first == 1)
    assert_eq(samples.records.get(shot, 0, 1), Some(first))
    if first == 0 {
      zeros += 1
    }
  }
  assert_true(zeros > 0 && zeros < 100)

  let trial = simulator.simulate(circuit)
  assert_eq(trial.records.shape(), (1, 1, 2))
  assert_eq(
    trial.records.to_array(),
    same_seed.simulate(circuit).records.to_array(),
  )
  // Check the collapse: both need to be the same according to bell state.
  let outcome = trial.records.get(0, 0, 0).unwrap()
  assert_true(outcome == 0 || outcome == 1)
  assert_eq(trial.records.get(0, 0, 1), Some(outcome))

  let amplitudes = trial.state.statevector().amplitudes()
  assert_eq(amplitudes.length(), 4)
  for i, amplitude in amplitudes {
    let expected = if i == outcome * 3 { 1.0 } else { 0.0 }
    assert_true((amplitude.re - expected).abs() < 1.0e-12)
    assert_true(amplitude.im.abs() < 1.0e-12)
  }
}

///|
test "gates after repeated measurements use the collapsed state in every shot" {
  let q = @circuit.QubitId(0U)
  let circuit = @circuit.Circuit::from_op([
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::H)),
      [q],
    ),
    @circuit.measure([q]),
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::X)),
      [q],
    ),
    @circuit.measure([q]),
  ])
  let simulator = @simulator.StateVectorSimulator::new(seed=19UL)
  let same_seed = @simulator.StateVectorSimulator::new(seed=19UL)
  let samples = simulator.run(circuit, repetitions=64)
  assert_eq(samples.records.shape(), (64, 1, 2))
  assert_eq(
    samples.records.to_array(),
    same_seed.run(circuit, repetitions=64).records.to_array(),
  )

  let mut zeros = 0
  for shot in 0..<64 {
    let before = samples.records.get(shot, 0, 0).unwrap()
    assert_true(before == 0 || before == 1)
    // The second measurement result must be equal to the inverse value of the first measurement result.
    assert_eq(samples.records.get(shot, 0, 1), Some(1 - before))
    zeros += if before == 0 { 1 } else { 0 }
  }
  assert_true(zeros > 0 && zeros < 64)
  let trial = simulator.simulate(circuit)
  let last = trial.records.get(0, 0, 1).unwrap()
  assert_eq(trial.records.get(0, 0, 0), Some(1 - last))
  assert_true(
    (trial.state.statevector().amplitude(last).abs_squared() - 1.0).abs() <
    1.0e-12,
  )
  assert_eq(simulator.run(circuit, repetitions=0).records.shape(), (0, 1, 2))
}

///|
test "state vector simulate_sweep binds grouped parameter pairs" {
  let q = @circuit.QubitId(0U)
  let theta = @circuit.Parameter::new("theta")
  let offset = @circuit.Parameter::new("offset")
  let half_pi = 3.141592653589793 / 2.0
  let gate = @gate.Gate::standard(
    @gate.StandardGate::RY(theta.expr() + offset.expr()),
  )
  let circuit = @circuit.Circuit::from_op([
    @circuit.Instruction::new(Gate(gate), [q]),
  ])
  let simulator = @simulator.StateVectorSimulator::new()
  let results = simulator.simulate_sweep(circuit, [
    [(theta, half_pi), (offset, -half_pi)],
    [(theta, half_pi), (offset, half_pi)],
  ])
  guard results is [Ok(ground), Ok(excited)] else {
    fail("expected two successful trials")
  }
  assert_true(ground.state.statevector().amplitude(1).abs_squared() < 1.0e-12)
  assert_true(
    (excited.state.statevector().amplitude(1).abs_squared() - 1.0).abs() <
    1.0e-12,
  )
}

///|
test "simulate rejects opaque gates without an implementation" {
  let gate = @circuit.Instruction::new(Opaque("x", [2.0]), [
    @circuit.QubitId(1U),
    @circuit.QubitId(0U),
  ])
  let circuit = @circuit.Circuit::from_op([gate])
  let result = Ok(@simulator.StateVectorSimulator::new().simulate(circuit)) catch {
    e => Err(e)
  }
  assert_true(result is Err(@simulator.StateError::InvalidGate(_)))
}
