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

///|
/// Read the latest measurement for a key.
pub(all) struct MeasurementValue(String)

///|
pub impl IntExpr for MeasurementValue with fn name(self) {
  self.0.escape()
}

///|
pub impl IntExpr for MeasurementValue with fn evaluate(self, record) {
  let digits = record.latest(self.0)
  if digits is [digit] {
    return digit
  }
  guard !digits.is_empty() else { raise InvalidCondition("empty measurement") }
  let mut value = 0
  for digit in digits {
    guard digit is (0 | 1) else {
      raise InvalidCondition("multi-target switch measurements must be binary")
    }
    guard value <= @int.MAX_VALUE >> 1 else {
      raise InvalidCondition("measurement value exceeds Int32")
    }
    value = (value << 1) | digit
  }
  value
}

///|
pub extend MeasurementValue with IntExpr::{name, evaluate}
