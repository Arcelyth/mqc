///|
/// A predicate over the current shot. 
/// Implement this trait to compare digits across keys 
/// or to supply a different rule for selecting a branch.
pub(open) trait Condition {
  fn evaluate(Self, &MeasurementRecord) -> Bool raise CircuitError
  fn name(Self) -> String = _
  /// Describe this predicate when it compares the current value of a whole
  /// register. Missing bits must read as zero. Other predicates return None.
  fn register_equality(Self) -> RegisterEquality? = _
}

///|
impl Condition with fn name(_) {
  "condition"
}

///|
impl Condition with fn register_equality(_) {
  None
}

///|
/// Combine named measurement tests with Boolean operators.
pub(all) enum MeasurementCondition {
  Nonzero(String)
  And(&Condition, &Condition)
  Or(&Condition, &Condition)
  Not(&Condition)
}

///|
pub impl Condition for MeasurementCondition with fn evaluate(self, records) {
  match self {
    Nonzero(key) => records.latest(key).iter().any(digit => digit != 0)
    And(left, right) => left.evaluate(records) && right.evaluate(records)
    Or(left, right) => left.evaluate(records) || right.evaluate(records)
    Not(inner) => !inner.evaluate(records)
  }
}

///|
pub impl Condition for MeasurementCondition with fn name(self) {
  match self {
    Nonzero(key) => key.escape() + " != 0"
    And(left, right) => "(" + left.name() + " and " + right.name() + ")"
    Or(left, right) => "(" + left.name() + " or " + right.name() + ")"
    Not(inner) => "not (" + inner.name() + ")"
  }
}

///|
/// Chained when calls are unwrapped outermost first. Evaluate them in the
/// original order, including later predicates when an earlier one is false.
pub(all) struct ChainedCondition(Array[&Condition])

///|
impl Condition for ChainedCondition with fn evaluate(self, record) {
  let mut enabled = true
  for i = self.0.length() - 1; i >= 0; i = i - 1 {
    let passes = self.0[i].evaluate(record)
    enabled = enabled && passes
  }
  enabled
}

///|
/// A comparison against all bits of a classical register. Index zero is the
/// least significant bit. Each bit reads its latest measurement under the
/// indexed register name, such as `flag[0]`.
pub(all) struct RegisterEquality {
  name : String
  bits : ReadOnlyArray[ClbitId]
  value : @bigint.BigInt
}

///|
pub extend MeasurementCondition with Condition::{name, evaluate}
