///|
test "evolve preserves phase and target order before terminal measurements" {
  let a = @circuit.QuditId::new(0U, 2U)
  let spectator = @circuit.QuditId::new(1U, 3U)
  let b = @circuit.QuditId::new(2U, 2U)
  let circuit = @circuit.Circuit::new([a, spectator, b])
  circuit.extend_ops([
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::H)),
      [b],
    ),
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::CX)),
      [b, a],
    ),
    @circuit.Instruction::new(
      Gate(@gate.Gate::standard(@gate.StandardGate::S)),
      [a],
    ),
    @circuit.measure([b, a]),
  ])
  // In wire order [a, spectator, b], the state is (|000> + i|101>) / sqrt(2).
  let state = @states.evolve(circuit)
  assert_eq(state.dim(), [2U, 3U, 2U])
  let amplitudes = state.amplitudes()
  assert_eq(amplitudes.length(), 12)
  let s = 1.0 / 2.0.sqrt()
  for i, amplitude in amplitudes {
    let expected_re = if i == 0 { s } else { 0.0 }
    let expected_im = if i == 7 { s } else { 0.0 }
    // Allow 1.0e-12 error.
    assert_true((amplitude.re - expected_re).abs() < 1.0e-12)
    assert_true((amplitude.im - expected_im).abs() < 1.0e-12)
  }
}

///|
test "evolve rejects gates after measurement" {
  let q = @circuit.QubitId(0U)
  let circuit = @circuit.Circuit::from_op([
    @circuit.measure([q]),
    @circuit.Instruction::new(Gate(@gate.Gate::standard(X)), [q]),
  ])
  let unsupported_fast_path = Ok(@states.evolve(circuit)) catch {
    error => Err(error)
  }
  assert_true(unsupported_fast_path is Err(@states.StateError::InvalidState(_)))
}

///|
test "an ideal delay preserves coherence between gates" {
  let q = @circuit.QubitId(0U)
  let h = @circuit.Instruction::new(Gate(@gate.Gate::standard(H)), [q])
  let delay = @circuit.Instruction::new(Delay(Ns(10.0)), [q])
  let circuit = @circuit.Circuit::from_op([h, delay, h])
  let state = @states.evolve(circuit)
  assert_true((state.amplitude(0).re - 1.0).abs() < 1.0e-12)
}
