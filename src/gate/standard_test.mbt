///|
test "standard gate inverses match their matrices and wire counts" {
  let gates : Array[@gate.StandardGate] = [
    I,
    X,
    Y,
    Z,
    H,
    S,
    Sdg,
    T,
    Tdg,
    SX,
    SXdg,
    Phase(0.5),
    R(0.5, 0.8),
    RX(0.5),
    RY(0.5),
    RZ(0.5),
    U(0.5, 0.8, -0.7),
    CH,
    CX,
    CY,
    CZ,
    CS,
    CSdg,
    CSX,
    CSXdg,
    CPhase(0.5),
    CRX(0.5),
    CRY(0.5),
    CRZ(0.5),
    CU(0.5, 0.8, -0.7, 0.2),
    Swap,
    ISwap,
    ISwapDg,
    DCX,
    DCXdg,
    ECR,
    RXX(0.5),
    RYY(0.5),
    RZZ(0.5),
    RZX(0.5),
    CCX,
    CCZ,
    CSwap,
  ]
  for gate in gates {
    let matrix = gate.matrix()
    assert_eq(1 << gate.shape().length(), matrix.rows())
    let product = matrix.matmul(gate.inverse().matrix())
    let identity = @maths.Matrix::identity(matrix.rows())
    for i, coefficient in product.coefficients() {
      assert_true((coefficient - identity.coefficients()[i]).abs() < 1.0e-12)
    }
  }
}
