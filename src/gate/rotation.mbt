///|
pub trait RotationAngle {
  /// Evaluate a finite angle in radians.
  fn to_angle(Self) -> Double raise GateError = _
  /// Return the expression used for parameter tracking and binding.
  fn expression(Self) -> @parameter.ParamExpr
}

///|
impl RotationAngle with fn to_angle(self) {
  self.expression().value() catch {
    @parameter.ParameterError::InvalidParameter(message)
    | @parameter.ParameterError::NameConflict(message) =>
      raise InvalidAngle(message)
  }
}

///|
pub impl RotationAngle for Double with fn expression(self) {
  @parameter.ParamExpr::constant(self)
}

///|
pub impl RotationAngle for Int32 with fn expression(self) {
  @parameter.ParamExpr::constant(self.to_double())
}

///|
pub impl RotationAngle for @parameter.ParamExpr with fn expression(self) {
  self
}

///|
impl Eq for &RotationAngle with fn equal(self, other) {
  self.expression() == other.expression()
}

///|
impl Debug for &RotationAngle with fn to_repr(self) {
  Debug::to_repr(self.expression())
}

///|
impl Neg for &RotationAngle with fn neg(self) {
  let angle = self.expression()
  if angle.constant_value() is Some(value) {
    (-value) as &RotationAngle
  } else {
    (-angle) as &RotationAngle
  }
}
