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

///|
test "decompose distinguishes identity from terminal gates and non-gate instructions" {
  let a = @circuit.QubitId(3U)
  let b = @circuit.QubitId(9U)
  let identity = @circuit.Instruction::new(Gate(@gate.Gate::standard(I)), [a])
  assert_true(identity.decompose() is Some([]))
  let theta = @circuit.Parameter::new("theta").expr()
  let terminal : Array[@gate.StandardGate] = [
    RX(theta),
    RY(theta),
    RZ(theta),
    U(0, 0, 0),
    CX,
  ]
  for gate in terminal {
    let targets = if gate is CX { [a, b] } else { [a] }
    let op = @circuit.Instruction::new(
      Gate(@gate.Gate::standard(gate)),
      targets,
    )
    assert_true(op.decompose() is None)
  }
  assert_true(@circuit.measure([a]).decompose() is None)
}
