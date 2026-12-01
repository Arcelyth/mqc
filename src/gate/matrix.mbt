///|
let zero : @maths.Complex = @maths.Complex::zero()

///|
let one : @maths.Complex = @maths.Complex::one()

///|
let imag : @maths.Complex = @maths.Complex::new(0.0, 1.0)

///|
let half_sqrt_two : Double = 0.7071067811865475244

///|
pub fn StandardGate::matrix(self : StandardGate) -> @maths.CMat raise GateError {
  match self {
    I => identity
    X => x_gate
    Y => y_gate
    Z => z_gate
    H => h_gate
    S => s_gate
    Sdg => sdg_gate
    T => t_gate
    Tdg => tdg_gate
    SX => sx_gate
    SXdg => sxdg_gate
    Phase(theta) => phase_matrix(@maths.Complex::exp_i(theta))
    R(theta, phi) => r_matrix(theta, phi)
    RX(theta) =>
      pauli_rotation(theta.to_angle(), 1, flips=1, negates=0, phase=one)
    RY(theta) =>
      pauli_rotation(theta.to_angle(), 1, flips=1, negates=1, phase=imag)
    RZ(theta) =>
      pauli_rotation(theta.to_angle(), 1, flips=0, negates=1, phase=one)
    U(theta, phi, lambda) => u_matrix(theta, phi, lambda, one)
    CH => ch_gate
    CX => cx_gate
    CY => cy_gate
    CZ => cz_gate
    CS => cs_gate
    CSdg => csdg_gate
    CSX => csx_gate
    CSXdg => csxdg_gate
    CPhase(theta) => controlled(Phase(theta).matrix(), 1)
    CRX(theta) => controlled(RX(theta).matrix(), 1)
    CRY(theta) => controlled(RY(theta).matrix(), 1)
    CRZ(theta) => controlled(RZ(theta).matrix(), 1)
    CU(theta, phi, lambda, gamma) =>
      controlled(u_matrix(theta, phi, lambda, @maths.Complex::exp_i(gamma)), 1)
    Swap => swap_gate
    ISwap => iswap_gate
    ISwapDg => iswapdg_gate
    DCX => dcx_gate
    DCXdg => dcxdg_gate
    ECR => ecr_gate
    RXX(theta) => pauli_rotation(theta, 2, flips=0b11, negates=0, phase=one)
    RYY(theta) => pauli_rotation(theta, 2, flips=0b11, negates=0b11, phase=-one)
    RZZ(theta) => pauli_rotation(theta, 2, flips=0, negates=0b11, phase=one)
    RZX(theta) => pauli_rotation(theta, 2, flips=0b10, negates=0b01, phase=one)
    CCX => ccx_gate
    CCZ => ccz_gate
    CSwap => cswap_gate
  }
}

///|
fn matrix2(
  a : @maths.Complex,
  b : @maths.Complex,
  c : @maths.Complex,
  d : @maths.Complex,
) -> @maths.CMat {
  let matrix = try! @maths.Matrix::from_array(2, 2, [a, b, c, d])
  matrix
}

///|
fn square(
  dimension : Int32,
  entry : (Int32, Int32) -> @maths.Complex,
) -> @maths.CMat {
  let matrix = try! @maths.Matrix::generate(dimension, dimension, entry)
  matrix
}

///|
fn identity_entry(row : Int32, col : Int32) -> @maths.Complex {
  if row == col {
    one
  } else {
    zero
  }
}

///|
fn phase_matrix(phase : @maths.Complex) -> @maths.CMat {
  matrix2(one, zero, zero, phase)
}

///|
fn r_matrix(theta : Double, phi : Double) -> @maths.CMat {
  let half_angle = theta * 0.5
  let diagonal = @maths.Complex::from_real(@math.cos(half_angle))
  let off_diagonal = @maths.Complex::new(0.0, -@math.sin(half_angle))
  let direction = @maths.Complex::exp_i(phi)
  matrix2(
    diagonal,
    direction.conj() * off_diagonal,
    direction * off_diagonal,
    diagonal,
  )
}

///|
fn u_matrix(
  theta : Double,
  phi : Double,
  lambda : Double,
  phase : @maths.Complex,
) -> @maths.CMat {
  let cos = @math.cos(theta * 0.5)
  let sin = @math.sin(theta * 0.5)
  let lambda_phase = @maths.Complex::exp_i(lambda)
  let phi_phase = phase * @maths.Complex::exp_i(phi)
  matrix2(
    phase.scale(cos),
    (phase * lambda_phase).scale(-sin),
    phi_phase.scale(sin),
    (phi_phase * lambda_phase).scale(cos),
  )
}

///|
fn controlled(base : @maths.CMat, controls : Int32) -> @maths.CMat {
  let active = (1 << controls) - 1
  square(base.rows() << controls, fn(row, col) {
    if (row & col & active) == active {
      base.at(row >> controls, col >> controls)
    } else {
      identity_entry(row, col)
    }
  })
}

///|
fn pauli_rotation(
  theta : Double,
  num_qubits : Int32,
  flips~ : Int32,
  negates~ : Int32,
  phase~ : @maths.Complex,
) -> @maths.CMat {
  let half_angle = theta * 0.5
  let diagonal = @maths.Complex::from_real(@math.cos(half_angle))
  let rotation = @maths.Complex::new(0.0, -@math.sin(half_angle)) * phase
  square(1 << num_qubits, fn(row, col) {
    let identity_part = if row == col { diagonal } else { zero }
    // Each set bit under a Y or Z adds a minus sign to the Pauli term.
    if row != (col ^ flips) {
      identity_part
    } else if ((col & negates).popcnt() & 1) == 0 {
      identity_part + rotation
    } else {
      identity_part - rotation
    }
  })
}

///|
fn on_basis(
  dimension : Int32,
  apply : (Int32) -> (Int32, @maths.Complex),
) -> @maths.CMat {
  square(dimension, fn(row, col) {
    let (destination, coefficient) = apply(col)
    if row == destination {
      coefficient
    } else {
      zero
    }
  })
}

///|
fn exchange(phase : @maths.Complex) -> @maths.CMat {
  on_basis(4, col => {
    match col {
      0b01 => (0b10, phase)
      0b10 => (0b01, phase)
      _ => (col, one)
    }
  })
}

///|
fn flip_if_set(value : Int32, control : Int32, target : Int32) -> Int32 {
  if (value & control) == 0 {
    value
  } else {
    value ^ target
  }
}

///|
fn double_cx(first_control : Int32, first_target : Int32) -> @maths.CMat {
  on_basis(4, col => {
    let middle = flip_if_set(col, first_control, first_target)
    (flip_if_set(middle, first_target, first_control), one)
  })
}

///|
fn ecr_entry(row : Int32, col : Int32) -> @maths.Complex {
  // ECR is I on the second operand times X on the first, minus
  // X on the second operand times Y on the first, all divided by sqrt(2).
  match row ^ col {
    0b01 => @maths.Complex::from_real(half_sqrt_two)
    0b11 =>
      if (col & 1) == 0 {
        @maths.Complex::new(0.0, -half_sqrt_two)
      } else {
        @maths.Complex::new(0.0, half_sqrt_two)
      }
    _ => zero
  }
}

///|
let identity : @maths.CMat = matrix2(one, zero, zero, one)

///|
let x_gate : @maths.CMat = matrix2(zero, one, one, zero)

///|
let y_gate : @maths.CMat = matrix2(zero, -imag, imag, zero)

///|
let z_gate : @maths.CMat = phase_matrix(-one)

///|
let h_gate : @maths.CMat = {
  let coefficient = @maths.Complex::from_real(half_sqrt_two)
  matrix2(coefficient, coefficient, coefficient, -coefficient)
}

///|
let s_gate : @maths.CMat = phase_matrix(imag)

///|
let sdg_gate : @maths.CMat = phase_matrix(-imag)

///|
let t_gate : @maths.CMat = phase_matrix(
  @maths.Complex::new(half_sqrt_two, half_sqrt_two),
)

///|
let tdg_gate : @maths.CMat = phase_matrix(
  @maths.Complex::new(half_sqrt_two, -half_sqrt_two),
)

///|
fn sx_matrix(sign : Double) -> @maths.CMat {
  let diagonal = @maths.Complex::new(0.5, sign * 0.5)
  let off_diagonal = diagonal.conj()
  matrix2(diagonal, off_diagonal, off_diagonal, diagonal)
}

///|
let sx_gate : @maths.CMat = sx_matrix(1.0)

///|
let sxdg_gate : @maths.CMat = sx_matrix(-1.0)

///|
let ch_gate : @maths.CMat = controlled(h_gate, 1)

///|
let cx_gate : @maths.CMat = controlled(x_gate, 1)

///|
let cy_gate : @maths.CMat = controlled(y_gate, 1)

///|
let cz_gate : @maths.CMat = controlled(z_gate, 1)

///|
let cs_gate : @maths.CMat = controlled(s_gate, 1)

///|
let csdg_gate : @maths.CMat = controlled(sdg_gate, 1)

///|
let csx_gate : @maths.CMat = controlled(sx_gate, 1)

///|
let csxdg_gate : @maths.CMat = controlled(sxdg_gate, 1)

///|
let swap_gate : @maths.CMat = exchange(one)

///|
let iswap_gate : @maths.CMat = exchange(imag)

///|
let iswapdg_gate : @maths.CMat = exchange(-imag)

///|
let dcx_gate : @maths.CMat = double_cx(0b01, 0b10)

///|
let dcxdg_gate : @maths.CMat = double_cx(0b10, 0b01)

///|
let ecr_gate : @maths.CMat = square(4, ecr_entry)

///|
let ccx_gate : @maths.CMat = controlled(x_gate, 2)

///|
let ccz_gate : @maths.CMat = controlled(z_gate, 2)

///|
let cswap_gate : @maths.CMat = controlled(swap_gate, 1)
