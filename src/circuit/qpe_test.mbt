///|
test "phase estimation writes three eighths as 011 and preserves the eigenstate" {
  let target = @circuit.QubitId(7U)
  let bits = [@circuit.QubitId(4U), @circuit.QubitId(1U), @circuit.QubitId(6U)]
  let gate = @gate.Gate::standard(Phase(3.0 * @math.PI / 4))
  let estimate = @circuit.qpe(gate, [target], bits[:])
  let input = @circuit.Circuit::new([bits[0], bits[1], bits[2], target])
  input.append(
    @circuit.Instruction::new(Gate(@gate.Gate::standard(X)), [target]),
  )
  let output = @states.evolve(input.concat(estimate))
  // The first three bits hold the estimate 011. The target stays at 1.
  assert_true(
    (output.amplitudes()[0b0111] - @maths.Complex::one()).abs() < 1.0e-12,
  )
}

///|
test "estimation and target wires must be disjoint" {
  let q = @circuit.QubitId(0U)
  let result = Ok(@circuit.qpe(@gate.Gate::standard(Z), [q], [q])) catch {
    e => Err(e)
  }
  assert_true(result is Err(@circuit.DuplicateQid(1)))
}
