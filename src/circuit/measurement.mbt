///|
/// A computational-basis measurement with a named record.
struct Measurement {
  key : String
  shape : @internal.Shape
}

///|
pub fn Measurement::key(self : Measurement) -> String {
  self.key
}

///|
pub fn[Q : Qid] measure(
  targets : Array[Q],
  key~ : String = "m",
) -> Instruction[Q] raise CircuitError {
  if targets.is_empty() || key == "" {
    raise InvalidState("measurement needs targets and a key")
  }
  Instruction::new(
    Measure({ key, shape: @internal.Shape::new(targets.map(q => q.dim())), }),
    targets,
  )
}
