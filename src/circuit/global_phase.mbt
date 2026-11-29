///|
struct GlobalPhase {
  angle : ParamExpr
  gate : &@gate.Gate?
}

///|
fn GlobalPhase::new(angle : ParamExpr) -> GlobalPhase {
  let gate : &@gate.Gate? = angle
    .constant_value()
    .map(value => {
      let gate = try! @gate.UnitaryGate::from_kernel("global phase", [], MonomialKernel::{
        columns: [0],
        phases: [@maths.Complex::exp_i(value)],
      })
      gate
    })
  { angle, gate, }
}

///|
fn[Q] GlobalPhase::instruction(angle : ParamExpr) -> Instruction[Q]? {
  guard angle.constant_value() != Some(0.0) else { return None }
  Some({
    operation: GlobalPhase(GlobalPhase::new(angle)),
    qubits: [],
    clbits: [],
  })
}

///|
/// Return the zero-wire gate when the phase has a numeric angle.
pub fn GlobalPhase::gate(self : GlobalPhase) -> &@gate.Gate? {
  self.gate
}
