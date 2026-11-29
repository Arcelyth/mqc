///|
/// A unitary operation on ordered wires.
pub(open) trait Gate {
  fn name(Self) -> String
  fn inverse(Self) -> &Gate
  fn shape(Self) -> @maths.Shape
  fn kernel(Self) -> &@kernel.UnitaryKernel
}
