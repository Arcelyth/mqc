///|
test "physical assignments stay independent across copies and follow remapped wires" {
  let a = @circuit.QubitId(0U)
  let b = @circuit.QubitId(1U)
  let circuit = @circuit.Circuit::new([a, b])
  circuit.set_physical_qubit(a, 3U)
  let copy = circuit.copy()
  copy.set_physical_qubit(b, 5U)
  assert_eq(circuit.physical_qubit(b), None)
  let mapped = copy.remap(q => if q == a { b } else { a })
  assert_eq(mapped.physical_qubit(b), Some(3U))
  assert_eq(mapped.physical_qubit(a), Some(5U))
}

///|
test "composing circuits rejects conflicting physical assignments before appending" {
  let a = @circuit.QubitId(0U)
  let b = @circuit.QubitId(1U)
  let circuit = @circuit.Circuit::new([a])
  circuit.set_physical_qubit(a, 4U)
  let body = @circuit.Circuit::new([b])
  body.set_physical_qubit(b, 4U)
  let duplicate = Ok(circuit.for_loop(1, body)) catch { e => Err(e) }
  assert_true(duplicate is Err(@circuit.CircuitError::InvalidState(_)))
  assert_eq(circuit.length(), 0)
  assert_eq(circuit.qids().length(), 1)

  let other = @circuit.Circuit::new([a])
  other.set_physical_qubit(a, 2U)
  let conflict = Ok(circuit.concat(other)) catch { e => Err(e) }
  assert_true(conflict is Err(@circuit.CircuitError::InvalidState(_)))
  assert_eq(circuit.concat(circuit).physical_qubit(a), Some(4U))
}
