///|
struct GlobalPhase {
  angle : ParamExpr
  gate : Gate?
}

///|
fn GlobalPhase::new(angle : ParamExpr) -> GlobalPhase {
  let gate = angle
    .constant_value()
    .map(value => Gate::{
      label: "global phase",
      shape: try! @maths.Shape::new([]),
      kernel_value: MonomialKernel::{
        columns: [0],
        phases: [@maths.Complex::exp_i(value)],
      },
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
pub fn GlobalPhase::gate(self : GlobalPhase) -> Gate? {
  self.gate
}
