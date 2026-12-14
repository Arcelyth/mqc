///|
struct GlobalPhase {
  angle : ParamExpr
  gate : @gate.Gate?
}

///|
fn GlobalPhase::new(angle : ParamExpr) -> GlobalPhase {
  let gate : @gate.Gate? = angle
    .constant_value()
    .map(value => {
      let gate = try! @gate.UnitaryGate::diagonal("global phase", [], [
        @maths.Complex::exp_i(value),
      ])
      gate
    })
  { angle, gate, }
}

///|
/// Create a phase instruction when the angle is nonzero or symbolic.
pub fn[Q] GlobalPhase::instruction(
  angle : ParamExpr,
) -> Instruction[Q]? raise ParameterError {
  GlobalPhase::from_validated_angle(angle.assign(Map([])))
}

///|
fn[Q] GlobalPhase::from_validated_angle(angle : ParamExpr) -> Instruction[Q]? {
  guard angle.constant_value() != Some(0.0) else { return None }
  Some({
    operation: GlobalPhase(GlobalPhase::new(angle)),
    qubits: [],
    clbits: [],
  })
}

///|
/// Return the zero-wire gate when the phase has a numeric angle.
pub fn GlobalPhase::gate(self : GlobalPhase) -> @gate.Gate? {
  self.gate
}

///|
/// Return the angle before parameter binding.
pub fn GlobalPhase::angle(self : GlobalPhase) -> ParamExpr {
  self.angle
}
