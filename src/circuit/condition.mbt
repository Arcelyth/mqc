///|
/// A predicate over the current shot. 
/// Implement this trait to compare digits across keys 
/// or to supply a different rule for selecting a branch.
pub(open) trait Condition {
  fn evaluate(Self, &MeasurementRecord) -> Bool raise CircuitError
  fn name(Self) -> String = _
  /// Return a structural representation of the predicate when available.
  ///
  /// Returns `None` when the predicate cannot be represented by a
  /// `ConditionExpr`.
  fn expression(Self) -> ConditionExpr? = _
}

///|
impl Condition with fn name(_) {
  "condition"
}

///|
impl Condition with fn expression(_) {
  None
}

///|
/// A structural representation of a condition predicate.
pub(all) enum ConditionExpr {
  Bit(ClbitId, Int32?)
  Register(String, ReadOnlyArray[ClbitId], @bigint.BigInt?)
  Measurement(MeasurementCondition)
}

///|
pub impl Condition for MeasurementCondition with fn expression(self) {
  Some(Measurement(self))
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
pub impl Condition for ChainedCondition with fn evaluate(self, record) {
  let mut enabled = true
  for i = self.0.length() - 1; i >= 0; i = i - 1 {
    let passes = self.0[i].evaluate(record)
    enabled = enabled && passes
  }
  enabled
}

///|
pub extend MeasurementCondition with Condition::{name, evaluate}
