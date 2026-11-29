///|
test "generic matrices preserve row-major tensor data" {
  let values = [0, 1, 2, 3, 4, 5]
  let matrix : @maths.Matrix[Int32] = @maths.Matrix::from_array(2, 3, values)
  values[5] = -1
  let exported = matrix.to_array()
  exported[5] = -1
  assert_eq(matrix.get(1, 2), Some(5))
  assert_eq(matrix.get(0, 3), None)
  let generated = @maths.Matrix::generate(2, 3, (row, col) => row * 3 + col)
  assert_eq(generated, matrix)
  assert_eq(@maths.Matrix::from_tensor(matrix.to_tensor()), matrix)
}

///|
test "complex adjoint and rectangular multiplication" {
  let i = @maths.Complex::new(0.0, 1.0)
  let one = @maths.Complex::one()
  let zero = @maths.Complex::zero()
  let two = @maths.Complex::from_real(2.0)
  let matrix : @maths.CMat = @maths.Matrix::from_array(2, 3, [
    i, zero, one, one, i, zero,
  ])
  let adjoint = matrix.adjoint()
  assert_eq(
    adjoint,
    @maths.Matrix::from_array(3, 2, [-i, one, zero, -i, one, zero]),
  )
  assert_eq(
    matrix.matmul(adjoint),
    @maths.Matrix::from_array(2, 2, [two, i, -i, two]),
  )
}

///|
test "multiplication with an empty inner dimension yields a zero matrix" {
  let left = @maths.Matrix::generate(2, 0, (_, _) => panic())
  let right = @maths.Matrix::from_array(0, 3, [])
  let zero = @maths.Matrix::from_array(
    2,
    3,
    Array::make(6, @maths.Complex::zero()),
  )
  assert_eq(left.matmul(right), zero)
}

///|
fn assert_matrix_error(
  construct : () -> @maths.CMat raise @maths.MatrixError,
  expected : @maths.MatrixError,
) -> Unit raise {
  let result = Ok(construct()) catch { error => Err(error) }
  assert_eq(result, Err(expected))
}

///|
test "matrix constructors and multiplication reject invalid inputs" {
  assert_matrix_error(
    () => @maths.Matrix::from_array(-1, 0, []),
    @maths.NegativeDimensions(-1, 0),
  )
  assert_matrix_error(
    () => @maths.Matrix::from_array(2, 2, []),
    @maths.InvalidLength(4, 0),
  )
  let tensor = @maths.Tensor::make([1, 1, 1], @maths.Complex::zero())
  assert_matrix_error(
    () => @maths.Matrix::from_tensor(tensor),
    @maths.RankMismatch(2, 3),
  )
  let tall = @maths.Matrix::from_array(65536, 0, [])
  let wide = @maths.Matrix::from_array(0, 65536, [])
  assert_matrix_error(
    () => tall.matmul(tall),
    @maths.IncompatibleDimensions(0, 65536),
  )
  assert_matrix_error(
    () => tall.matmul(wide),
    @maths.DimensionOverflow(65536, 65536),
  )
}

///|
test "Hermitian generation mirrors the lower triangle" {
  let lower = @maths.Complex::new(2.0, 3.0)
  let matrix = @maths.Matrix::generate_hermitian(
    2,
    diagonal=i => (i + 1).to_double(),
    lower=(row, col) => {
      guard! row == 1 && col == 0
      lower
    },
  )
  assert_eq(matrix.to_array(), [
    @maths.Complex::one(),
    lower.conj(),
    lower,
    @maths.Complex::from_real(2.0),
  ])
}
