///|
pub fn[Q : @circuit.Qid] i(
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Gate(@gate.Gate::standard(@gate.StandardGate::I)), [
    target,
  ])
}

///|
pub fn[Q : @circuit.Qid] x(
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Gate(@gate.Gate::standard(@gate.StandardGate::X)), [
    target,
  ])
}

///|
pub fn[Q : @circuit.Qid] y(
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Gate(@gate.Gate::standard(@gate.StandardGate::Y)), [
    target,
  ])
}

///|
pub fn[Q : @circuit.Qid] z(
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Gate(@gate.Gate::standard(@gate.StandardGate::Z)), [
    target,
  ])
}

///|
pub fn[Q : @circuit.Qid] h(
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Gate(@gate.Gate::standard(@gate.StandardGate::H)), [
    target,
  ])
}

///|
pub fn[Q : @circuit.Qid] s(
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Gate(@gate.Gate::standard(@gate.StandardGate::S)), [
    target,
  ])
}

///|
pub fn[Q : @circuit.Qid] t(
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Gate(@gate.Gate::standard(@gate.StandardGate::T)), [
    target,
  ])
}

///|
pub fn[Q : @circuit.Qid] rx(
  angle : &@gate.RotationAngle,
  target : Q,
) -> @circuit.Instruction[Q] raise {
  @circuit.Instruction::new(
    Gate(@gate.Gate::standard(@gate.StandardGate::RX(angle))),
    [target],
  )
}

///|
pub fn[Q : @circuit.Qid] ry(
  angle : &@gate.RotationAngle,
  target : Q,
) -> @circuit.Instruction[Q] raise {
  @circuit.Instruction::new(
    Gate(@gate.Gate::standard(@gate.StandardGate::RY(angle))),
    [target],
  )
}

///|
pub fn[Q : @circuit.Qid] rz(
  angle : &@gate.RotationAngle,
  target : Q,
) -> @circuit.Instruction[Q] raise {
  @circuit.Instruction::new(
    Gate(@gate.Gate::standard(@gate.StandardGate::RZ(angle))),
    [target],
  )
}

///|
pub fn[Q : @circuit.Qid] phase(
  angle : Double,
  target : Q,
) -> @circuit.Instruction[Q] raise {
  check_angle(angle)
  @circuit.Instruction::new(
    Gate(@gate.Gate::standard(@gate.StandardGate::Phase(angle))),
    [target],
  )
}

///|
#alias(cx)
pub fn[Q : @circuit.Qid] cnot(
  control : Q,
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(
    Gate(@gate.Gate::standard(@gate.StandardGate::CX)),
    [control, target],
  )
}

///|
pub fn[Q : @circuit.Qid] cy(
  control : Q,
  target : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(
    Gate(@gate.Gate::standard(@gate.StandardGate::CY)),
    [control, target],
  )
}

///|
pub fn[Q : @circuit.Qid] cz(
  first : Q,
  second : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(
    Gate(@gate.Gate::standard(@gate.StandardGate::CZ)),
    [first, second],
  )
}

///|
pub fn[Q : @circuit.Qid] swap(
  first : Q,
  second : Q,
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(
    Gate(@gate.Gate::standard(@gate.StandardGate::Swap)),
    [first, second],
  )
}

///|
pub fn[Q : @circuit.Qid] measure(
  targets : Array[Q],
  key~ : String = "m",
) -> @circuit.Instruction[Q] raise {
  @circuit.measure(targets, key~)
}

///|
/// Wait on all targets together for the given duration.
pub fn[Q : @circuit.Qid] delay(
  duration : @circuit.Duration,
  targets : Array[Q],
) -> @circuit.Instruction[Q] raise @circuit.CircuitError {
  @circuit.Instruction::new(Delay(duration), targets)
}

///|
/// Reset the target qubit or qudit to its ground state.
/// The wire can be used again by later operations in the same circuit.
pub fn[Q : @circuit.Qid] reset(target : Q) -> @circuit.Instruction[Q] raise {
  @circuit.Instruction::new(Channel(@qinfo.Channel::reset(target.dim())), [
    target,
  ])
}

///|
fn check_angle(angle : Double) -> Unit raise @gate.GateError {
  if !angle.is_finite() {
    raise InvalidAngle("angle must be finite")
  }
}
