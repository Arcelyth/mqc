///|
/// An immutable unitary gate.
struct Gate {
  label : String
  shape : @maths.Shape
  /// Immutable numerical kernel, shared by derived values when possible.
  kernel_value : &UnitaryKernel
}

///|
/// Check the shape, finite entries, and unitarity before accepting a matrix.
/// For a matrix of dimension d, the entries use row-major order.
///
/// $$
/// U^\dagger U = I,\qquad \mathrm{offset}(r,c) = r d + c.
/// $$
///
/// The tolerance must be finite, positive, and at most 0.000001. It bounds
/// absolute errors in column inner products. Accepted entries are kept without normalization.
pub fn Gate::unitary(
  name : String,
  dimensions : Array[UInt32],
  matrix : Array[@maths.Complex],
  tolerance~ : Double = 1.0e-10,
) -> Gate raise {
  if tolerance.is_nan() ||
    tolerance.is_inf() ||
    tolerance <= 0.0 ||
    tolerance > 1.0e-6 {
    raise InvalidGate("tolerance must be finite and in (0, 1e-6]")
  }
  let shape = @maths.Shape::new(dimensions)
  let size = shape.size()
  let entries = size.to_int64() * size.to_int64()
  if entries > 2147483647L {
    raise SizeLimit(2147483647)
  }
  if matrix.length().to_int64() != entries {
    raise InvalidGate("matrix size does not match the shape")
  }
  for entry in matrix {
    if !entry.is_finite() {
      raise InvalidGate("matrix entries must be finite")
    }
  }
  for col in 0..<size {
    for other in col..<size {
      let mut re = 0.0
      let mut im = 0.0
      for row in 0..<size {
        let a = matrix[row * size + col]
        let b = matrix[row * size + other]
        re += a.re * b.re + a.im * b.im
        im += a.re * b.im - a.im * b.re
      }
      let expected = if col == other { 1.0 } else { 0.0 }
      if (re - expected).abs() > tolerance ||
        im.abs() > tolerance ||
        re.is_nan() ||
        re.is_inf() ||
        im.is_nan() ||
        im.is_inf() {
        raise InvalidGate("matrix is not unitary")
      }
    }
  }
  { label: name, shape, kernel_value: matrix_kernel(matrix.copy(), size), }
}

///|
/// Bind a custom unitary kernel to a shape.
pub fn Gate::from_kernel(
  name : String,
  dimensions : Array[UInt32],
  kernel : &UnitaryKernel,
) -> Gate raise {
  let shape = @maths.Shape::new(dimensions)
  let size = shape.size()
  if LinearKernel::size(kernel) != size {
    raise InvalidGate("kernel dimension or workspace is invalid")
  }
  { label: name, shape, kernel_value: kernel, }
}

///|
/// Constructs a monomial unitary gate from a column permutation and phase factors.
pub fn Gate::monomial(
  name : String,
  dimensions : Array[UInt32],
  columns : Array[Int32],
  phases : Array[@maths.Complex],
) -> Gate raise {
  let shape = @maths.Shape::new(dimensions)
  let size = shape.size()
  if columns.length() != size || phases.length() != size {
    raise InvalidGate("permutation size does not match the shape")
  }
  let seen = Array::make(size, false)
  for row, col in columns {
    if col < 0 || col >= size || seen[col] {
      raise InvalidGate("columns must be a permutation")
    }
    seen[col] = true
    let phase = phases[row]
    if !phase.is_finite() || (phase.abs_squared() - 1.0).abs() > 1.0e-10 {
      raise InvalidGate("phases must have unit magnitude")
    }
  }
  {
    label: name,
    shape,
    kernel_value: MonomialKernel::{
      columns: columns.copy(),
      phases: phases.copy(),
    },
  }
}

///|
/// Create a diagonal unitary from one phase per basis state.
pub fn Gate::diagonal(
  name : String,
  dimensions : Array[UInt32],
  phases : Array[@maths.Complex],
) -> Gate raise {
  Gate::monomial(
    name,
    dimensions,
    Array::makei(phases.length(), i => i),
    phases,
  )
}

///|
pub fn Gate::name(self : Gate) -> String {
  self.label
}

///|
pub fn Gate::dim(self : Gate) -> Array[UInt32] {
  self.shape.to_array()
}

///|
pub fn Gate::arity(self : Gate) -> Int32 {
  self.shape.length()
}

///|
pub fn Gate::size(self : Gate) -> Int32 {
  self.shape.size()
}

///|
pub fn Gate::shape(self : Gate) -> @maths.Shape {
  self.shape
}

///|
/// Return the immutable unitary kernel for this gate.
pub fn Gate::kernel(self : Gate) -> &UnitaryKernel {
  self.kernel_value
}

///|
/// Return the inverse unitary using the kernel's adjoint.
pub fn Gate::adjoint(self : Gate) -> Gate {
  {
    label: self.label + "†",
    shape: self.shape,
    kernel_value: self.kernel_value.adjoint(),
  }
}

///|
/// Create a controlled version of this gate by prepending control wires.
/// Apply this gate only when all control wires match their specified control values.
///
/// `control_dimensions` specifies the dimension of each control wire.
/// `control_values` specifies the required basis-state value of each control wire to activate the gate. 
/// For example, control values [1, 2] activate the gate when the first two
/// control wires have basis digits 1 and 2, respectively. The default for
/// each control is its highest basis digit.
pub fn Gate::controlled(
  self : Gate,
  control_dimensions~ : Array[UInt32] = [2U],
  control_values? : Array[UInt32],
) -> Gate raise {
  let shape = control_dimensions.copy()
  for i in 0..<self.shape.length() {
    shape.push(self.shape[i])
  }

  let controlled_shape = @maths.Shape::new(shape)
  let values = control_values.unwrap_or_else(fn() {
    control_dimensions.map(fn(dimension) { dimension - 1U })
  })
  if values.length() != control_dimensions.length() {
    raise TargetCount(control_dimensions.length(), values.length())
  }

  let mut block = 0
  for i, dimension in control_dimensions {
    if values[i] >= dimension {
      raise InvalidGate("control value must be smaller than its wire dimension")
    }
    block = block * dimension.reinterpret_as_int() +
      values[i].reinterpret_as_int()
  }
  if control_dimensions.is_empty() {
    return self
  }
  Gate::from_kernel("C(" + self.label + ")", shape, ControlledKernel::{
    inner: self.kernel_value,
    size: controlled_shape.size(),
    offset: block * self.size(),
  })
}

///|
/// Export the unitary matrix.
pub fn Gate::matrix(self : Gate) -> @maths.CMat raise @maths.MatrixError {
  let size = self.size()
  let entries = size.to_int64() * size.to_int64()
  if entries > 2147483647L {
    raise @maths.MatrixError::DimensionOverflow(size, size)
  }
  let matrix = Array::make(entries.to_int(), @maths.Complex::zero())
  let input_re = Array::make(size, 0.0)
  let input_im = Array::make(size, 0.0)
  let re = Array::make(size, 0.0)
  let im = Array::make(size, 0.0)
  let kernel = self.kernel()
  for column in 0..<size {
    input_re[column] = 1.0
    LinearKernel::apply(kernel, {
      input_re: input_re[:],
      input_im: input_im[:],
      output_re: re.mut_view(),
      output_im: im.mut_view(),
    })
    for row in 0..<size {
      matrix[row * size + column] = @maths.Complex::new(re[row], im[row])
    }
    input_re[column] = 0.0
  }
  @maths.Matrix::from_array(size, size, matrix)
}

///|
pub impl Debug for Gate with fn to_repr(self) {
  Debug::to_repr((self.label, self.shape.to_array()))
}

///|
pub extend Gate with Debug::{to_repr}
