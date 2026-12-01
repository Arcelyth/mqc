///|
#derive(Eq, @debug.Debug)
pub(all) enum StandardGate {
  I
  X
  Y
  Z
  H
  S
  Sdg
  T
  Tdg
  SX
  SXdg
  Phase(Double)
  R(Double, Double)
  RX(&RotationAngle)
  RY(&RotationAngle)
  RZ(&RotationAngle)
  U(Double, Double, Double)
  CH
  CX
  CY
  CZ
  CS
  CSdg
  CSX
  CSXdg
  CPhase(Double)
  CRX(Double)
  CRY(Double)
  CRZ(Double)
  CU(Double, Double, Double, Double)
  Swap
  ISwap
  ISwapDg
  DCX
  DCXdg
  ECR
  RXX(Double)
  RYY(Double)
  RZZ(Double)
  RZX(Double)
  CCX
  CCZ
  CSwap
}

///|
pub extend StandardGate with Eq::{equal, not_equal}

///|
pub extend StandardGate with @debug.Debug::{to_repr}

///|
fn StandardGate::parameters(self : StandardGate) -> Array[@parameter.Parameter] {
  match self {
    RX(angle) | RY(angle) | RZ(angle) => angle.expression().parameters()
    _ => []
  }
}

///|
fn StandardGate::assign_parameters(
  self : StandardGate,
  bindings : Map[@parameter.Parameter, @parameter.ParamExpr],
) -> StandardGate raise @parameter.ParameterError {
  match self {
    RX(angle) => RX(angle.expression().assign(bindings))
    RY(angle) => RY(angle.expression().assign(bindings))
    RZ(angle) => RZ(angle.expression().assign(bindings))
    _ => self
  }
}

///|
pub fn StandardGate::name(self : StandardGate) -> String {
  match self {
    I => "id"
    X => "x"
    Y => "y"
    Z => "z"
    H => "h"
    S => "s"
    Sdg => "sdg"
    T => "t"
    Tdg => "tdg"
    SX => "sx"
    SXdg => "sxdg"
    Phase(_) => "p"
    R(_, _) => "r"
    RX(_) => "rx"
    RY(_) => "ry"
    RZ(_) => "rz"
    U(_, _, _) => "u"
    CH => "ch"
    CX => "cx"
    CY => "cy"
    CZ => "cz"
    CS => "cs"
    CSdg => "csdg"
    CSX => "csx"
    CSXdg => "csxdg"
    CPhase(_) => "cp"
    CRX(_) => "crx"
    CRY(_) => "cry"
    CRZ(_) => "crz"
    CU(_, _, _, _) => "cu"
    Swap => "swap"
    ISwap => "iswap"
    ISwapDg => "iswapdg"
    DCX => "dcx"
    DCXdg => "dcxdg"
    ECR => "ecr"
    RXX(_) => "rxx"
    RYY(_) => "ryy"
    RZZ(_) => "rzz"
    RZX(_) => "rzx"
    CCX => "ccx"
    CCZ => "ccz"
    CSwap => "cswap"
  }
}

///|
/// Returns the adjoint of the gate in the same operand order, including the
/// adjoint's global phase.
///
/// $$U(\theta, \phi, \lambda)^\dagger = U(-\theta, -\lambda, -\phi)$$
pub fn StandardGate::inverse(self : StandardGate) -> StandardGate {
  match self {
    S => Sdg
    Sdg => S
    T => Tdg
    Tdg => T
    SX => SXdg
    SXdg => SX
    Phase(theta) => Phase(-theta)
    R(theta, phi) => R(-theta, phi)
    RX(theta) => RX(-theta)
    RY(theta) => RY(-theta)
    RZ(theta) => RZ(-theta)
    U(theta, phi, lambda) => U(-theta, -lambda, -phi)
    CS => CSdg
    CSdg => CS
    CSX => CSXdg
    CSXdg => CSX
    CPhase(theta) => CPhase(-theta)
    CRX(theta) => CRX(-theta)
    CRY(theta) => CRY(-theta)
    CRZ(theta) => CRZ(-theta)
    CU(theta, phi, lambda, gamma) => CU(-theta, -lambda, -phi, -gamma)
    ISwap => ISwapDg
    ISwapDg => ISwap
    DCX => DCXdg
    DCXdg => DCX
    RXX(theta) => RXX(-theta)
    RYY(theta) => RYY(-theta)
    RZZ(theta) => RZZ(-theta)
    RZX(theta) => RZX(-theta)
    I | X | Y | Z | H | CH | CX | CY | CZ | Swap | ECR | CCX | CCZ | CSwap =>
      self
  }
}

///|
let single_qubit : @maths.Shape = try! @maths.Shape::new([2U])

///|
let two_qubits : @maths.Shape = try! @maths.Shape::new([2U, 2U])

///|
let three_qubits : @maths.Shape = try! @maths.Shape::new([2U, 2U, 2U])

///|
pub fn StandardGate::shape(self : StandardGate) -> @maths.Shape {
  match self {
    I
    | X
    | Y
    | Z
    | H
    | S
    | Sdg
    | T
    | Tdg
    | SX
    | SXdg
    | Phase(_)
    | R(_, _)
    | RX(_)
    | RY(_)
    | RZ(_)
    | U(_, _, _) => single_qubit
    CH
    | CX
    | CY
    | CZ
    | CS
    | CSdg
    | CSX
    | CSXdg
    | CPhase(_)
    | CRX(_)
    | CRY(_)
    | CRZ(_)
    | CU(_, _, _, _)
    | Swap
    | ISwap
    | ISwapDg
    | DCX
    | DCXdg
    | ECR
    | RXX(_)
    | RYY(_)
    | RZZ(_)
    | RZX(_) => two_qubits
    CCX | CCZ | CSwap => three_qubits
  }
}
