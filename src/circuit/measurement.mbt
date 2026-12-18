///|
/// A computational-basis measurement with a named record.
struct Measurement {
  key : String
  shape : @maths.Shape
}

///|
pub fn Measurement::key(self : Measurement) -> String {
  self.key
}

///|
pub fn[Q : Qid] measure(
  targets : Array[Q],
  key~ : String = "m",
) -> Instruction[Q] raise {
  if targets.is_empty() || key == "" {
    raise InvalidState("measurement needs targets and a key")
  }
  let shape = @maths.Shape::new(targets.map(q => q.dim()))
  Instruction::new(Measure({ key, shape, }), targets)
}
