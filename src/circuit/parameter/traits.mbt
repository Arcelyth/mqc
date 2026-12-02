///|
/// A source of parameter bindings in execution order.
pub(open) trait Sweepable {
  fn bindings(Self) -> Iter[&ParameterBindings]
}

///|
pub impl Sweepable for Map[Parameter, Double] with fn bindings(self) {
  Iter::singleton(self as &ParameterBindings)
}

///|
pub impl Sweepable for (Parameter, Double) with fn bindings(self) {
  Iter::singleton(self as &ParameterBindings)
}

///|
pub impl[B : ParameterBindings] Sweepable for Array[B] with fn bindings(self) {
  self.iter().map(binding => binding as &ParameterBindings)
}

///|
pub impl[B : ParameterBindings] Sweepable for Iter[B] with fn bindings(self) {
  self.map(binding => binding as &ParameterBindings)
}

///|
/// The parameter values for one circuit binding.
pub(open) trait ParameterBindings {
  fn pairs(Self) -> Iter[(Parameter, Double)]
}

///|
pub impl ParameterBindings for Map[Parameter, Double] with fn pairs(self) {
  self.iter()
}

///|
pub impl ParameterBindings for (Parameter, Double) with fn pairs(self) {
  Iter::singleton(self)
}

///|
pub impl ParameterBindings for Array[(Parameter, Double)] with fn pairs(self) {
  self.iter()
}
