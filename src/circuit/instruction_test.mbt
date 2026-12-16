///|
test "instruction copies its targets and classical bits" {
  let q = @circuit.QubitId(3U)
  let bit = @circuit.ClbitId(8U)
  let targets = [q]
  let clbits = [bit]
  let inst = @circuit.Instruction::new(
    @circuit.measure(targets).operation(),
    targets,
    clbits~,
  )
  targets[0] = @circuit.QubitId(0U)
  clbits[0] = @circuit.ClbitId(0U)
  assert_eq(inst.targets(), [q])
  assert_eq(inst.clbits(), [bit])
}

///|
test "delay rejects invalid durations and operands" {
  let q = @circuit.QubitId(0U)
  let invalid : Array[@circuit.Duration] = [
    Ns(-1.0),
    Us(1.0 / 0.0),
    S(0.0 / 0.0),
  ]
  for duration in invalid {
    let result = Ok(@circuit.Instruction::new(Delay(duration), [q])) catch {
      e => Err(e)
    }
    assert_true(result is Err(@circuit.CircuitError::InvalidState(_)))
  }
  let op : @circuit.Operation[@circuit.Qubit] = Delay(Dt(1UL))
  let empty = Ok(@circuit.Instruction::new(op, [])) catch { e => Err(e) }
  assert_true(empty is Err(@circuit.CircuitError::InvalidState(_)))
  let classical = Ok(
    @circuit.Instruction::new(op, [q], clbits=[@circuit.ClbitId(0U)]),
  ) catch {
    e => Err(e)
  }
  assert_true(classical is Err(@circuit.CircuitError::InvalidState(_)))
}
