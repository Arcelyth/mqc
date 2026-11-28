///|
pub fn[Q : @circuit.Qid] i(
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Gate(@gates.i()), [target])
}

///|
pub fn[Q : @circuit.Qid] x(
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Gate(@gates.x()), [target])
}

///|
pub fn[Q : @circuit.Qid] y(
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Gate(@gates.y()), [target])
}

///|
pub fn[Q : @circuit.Qid] z(
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Gate(@gates.z()), [target])
}

///|
pub fn[Q : @circuit.Qid] h(
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Gate(@gates.h()), [target])
}

///|
pub fn[Q : @circuit.Qid] s(
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Gate(@gates.s()), [target])
}

///|
pub fn[Q : @circuit.Qid] t(
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Gate(@gates.t()), [target])
}

///|
pub fn[Q : @circuit.Qid] rx(
  angle : Double,
  target : Q,
) -> @circuit.Instruction[Q] raise {
  @circuit.Instruction::new(Gate(@gates.rx(angle)), [target])
}

///|
pub fn[Q : @circuit.Qid] ry(
  angle : Double,
  target : Q,
) -> @circuit.Instruction[Q] raise {
  @circuit.Instruction::new(Gate(@gates.ry(angle)), [target])
}

///|
pub fn[Q : @circuit.Qid] rz(
  angle : Double,
  target : Q,
) -> @circuit.Instruction[Q] raise {
  @circuit.Instruction::new(Gate(@gates.rz(angle)), [target])
}

///|
pub fn[Q : @circuit.Qid] phase(
  angle : Double,
  target : Q,
) -> @circuit.Instruction[Q] raise {
  @circuit.Instruction::new(Gate(@gates.phase(angle)), [target])
}

///|
#alias(cx)
pub fn[Q : @circuit.Qid] cnot(
  control : Q,
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Gate(@gates.cnot()), [control, target])
}

///|
pub fn[Q : @circuit.Qid] cy(
  control : Q,
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Gate(@gates.cy()), [control, target])
}

///|
pub fn[Q : @circuit.Qid] cz(
  first : Q,
  second : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Gate(@gates.cz()), [first, second])
}

///|
pub fn[Q : @circuit.Qid] swap(
  first : Q,
  second : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Gate(@gates.swap()), [first, second])
}

///|
pub fn[Q : @circuit.Qid] measure(
  targets : Array[Q],
  key~ : String = "m",
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.measure(targets, key~)
}

///|
/// Reset the target qubit or qudit to its ground state.
/// The wire can be used again by later operations in the same circuit.
pub fn[Q : @circuit.Qid] reset(
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Channel(@circuit.Channel::reset(target.dim())), [
    target,
  ])
}
