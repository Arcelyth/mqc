///|
#derive(Eq, @debug.Debug)
pub(all) suberror MatrixError {
  NegativeDimensions(Int32, Int32)
  DimensionOverflow(Int32, Int32)
  InvalidLength(Int32, Int32)
  IncompatibleDimensions(Int32, Int32)
  RankMismatch(Int32, Int32)
}

///|
/// An immutable rank-two tensor.
#derive(Eq, @debug.Debug)
pub struct Matrix[T](Tensor[T])

///|
/// A matrix with complex coefficients.
pub type CMat = Matrix[Complex]

///|
fn checked_matrix_shape(rows : Int32, cols : Int32) -> Shape raise MatrixError {
  checked_tensor_shape([rows, cols]) catch {
    NegativeExtent(_, _) => raise NegativeDimensions(rows, cols)
    _ => raise DimensionOverflow(rows, cols)
  }
}

///|
pub fn[T] Matrix::from_tensor(
  tensor : Tensor[T],
) -> Matrix[T] raise MatrixError {
  guard tensor.rank() == 2 else { raise RankMismatch(2, tensor.rank()) }
  Matrix(tensor)
}

///|
pub fn[T] Matrix::to_tensor(self : Matrix[T]) -> Tensor[T] {
  self.0
}

///|
pub fn[T] Matrix::from_array(
  rows : Int32,
  cols : Int32,
  values : Array[T],
) -> Matrix[T] raise MatrixError {
  let shape = checked_matrix_shape(rows, cols)
  let count = shape.size()
  if values.length() != count {
    raise InvalidLength(count, values.length())
  }
  Matrix({ shape, values: FixedArray::makei(count, i => values[i]), })
}

///|
pub fn[T] Matrix::generate(
  rows : Int32,
  cols : Int32,
  coefficient : (Int32, Int32) -> T,
) -> Matrix[T] raise MatrixError {
  let shape = checked_matrix_shape(rows, cols)
  generate_matrix(shape, shape.size(), coefficient)
}

///|
/// Generates a Hermitian matrix from its real diagonal and lower triangle.
///
/// $$H_{ij} = \overline{H_{ji}}$$
pub fn Matrix::generate_hermitian(
  size : Int32,
  diagonal~ : (Int32) -> Double,
  lower~ : (Int32, Int32) -> Complex,
) -> CMat raise MatrixError {
  let shape = checked_matrix_shape(size, size)
  let count = shape.size()
  let values = FixedArray::make(count, Complex::zero())
  for row in 0..<size {
    let start = row * size
    values[start + row] = Complex::from_real(diagonal(row))
    for col in 0..<row {
      let value = lower(row, col)
      values[start + col] = value
      values[col * size + row] = value.conj()
    }
  }
  Matrix({ shape, values, })
}

///|
fn[T] generate_matrix(
  shape : Shape,
  count : Int32,
  coefficient : (Int32, Int32) -> T,
) -> Matrix[T] {
  let cols = shape.extent(1)
  let values = FixedArray::makei(count, i => coefficient(i / cols, i % cols))
  Matrix({ shape, values, })
}

///|
pub fn Matrix::identity(size : Int32) -> CMat raise MatrixError {
  Matrix::generate(size, size, (row, col) => {
    if row == col {
      Complex::one()
    } else {
      Complex::zero()
    }
  })
}

///|
pub fn[T] Matrix::rows(self : Matrix[T]) -> Int32 {
  self.0.shape.extent(0)
}

///|
pub fn[T] Matrix::cols(self : Matrix[T]) -> Int32 {
  self.0.shape.extent(1)
}

///|
fn[T] Matrix::contains(self : Matrix[T], row : Int32, col : Int32) -> Bool {
  row >= 0 && row < self.rows() && col >= 0 && col < self.cols()
}

///|
pub fn[T] Matrix::get(self : Matrix[T], row : Int32, col : Int32) -> T? {
  if self.contains(row, col) {
    Some(self.0.values[row * self.cols() + col])
  } else {
    None
  }
}

///|
pub fn[T] Matrix::at(self : Matrix[T], row : Int32, col : Int32) -> T {
  if !self.contains(row, col) {
    abort("matrix index out of bounds")
  }
  self.0.values[row * self.cols() + col]
}

///|
/// Borrows all coefficnts in row-major order without copying.
pub fn[T] Matrix::coefficients(self : Matrix[T]) -> ArrayView[T] {
  self.0.elements()
}

///|
pub fn[T] Matrix::to_array(self : Matrix[T]) -> Array[T] {
  self.0.to_array()
}

///|
/// Returns the conjugate transpose of this matrix.
///
/// $$(A^\dagger)_{ij} = \overline{A_{ji}}$$
pub fn Matrix::adjoint(self : CMat) -> CMat {
  let cols = self.cols()
  let values = self.0.values
  let shape = try! Shape::from_signed([cols, self.rows()])
  generate_matrix(shape, values.length(), (row, col) => {
    values[col * cols + row].conj()
  })
}

///|
/// Returns the product of this matrix and `other`.
///
/// $$(AB)_{ij} = \sum_k A_{ik} B_{kj}$$
pub fn Matrix::matmul(self : CMat, other : CMat) -> CMat raise MatrixError {
  if self.cols() != other.rows() {
    raise IncompatibleDimensions(self.cols(), other.rows())
  }
  let rows = self.rows()
  let shape = checked_matrix_shape(rows, other.cols())
  let count = shape.size()
  let values = FixedArray::make(count, Complex::zero())
  if count != 0 {
    for row = 0; row < rows; row = row + 1 {
      self.multiply_row(other, row, values)
    }
  }
  Matrix({ shape, values, })
}

///|
fn Matrix::multiply_row(
  self : CMat,
  other : CMat,
  row : Int32,
  values : FixedArray[Complex],
) -> Unit {
  let inner = self.cols()
  let cols = other.cols()
  let left_values = self.0.values
  let right_values = other.0.values
  let left_base = row * inner
  let result_base = row * cols
  for k = 0; k < inner; k = k + 1 {
    let left = left_values[left_base + k]
    let right_base = k * cols
    for col = 0; col < cols; col = col + 1 {
      let result = result_base + col
      values[result] = values[result] + left * right_values[right_base + col]
    }
  }
}

///|
pub extend MatrixError with Eq::{equal, not_equal}

///|
pub extend MatrixError with @debug.Debug::{to_repr}

///|
pub extend Matrix with Eq::{equal, not_equal}

///|
pub extend Matrix with @debug.Debug::{to_repr}
