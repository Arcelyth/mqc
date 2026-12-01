///|
/// Reject unresolved parameters before executing an instruction.
fn check_instruction(
  instruction : @circuit.Instruction[Int32],
) -> Unit raise StateError {
  let names = instruction.parameters()
  if !names.is_empty() {
    raise InvalidState("unbound parameters: " + names.join(", "))
  }
}
