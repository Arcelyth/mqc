///|
/// An immutable unitary gate.
struct UnitaryGate {
  label : String
  shape : @maths.Shape
  kernel_value : &@kernel.UnitaryKernel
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
pub fn UnitaryGate::unitary(
  name : String,
  dimensions : Array[UInt32],
  matrix : Array[@maths.Complex],
  tolerance~ : Double = 1.0e-10,
) -> UnitaryGate raise {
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
    raise InvalidGate("matrix exceeds the index range")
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
  { label: name, shape, kernel_value: matrix_kernel(matrix.copy()[:], size), }
}

///|
/// Bind a custom unitary kernel to a shape.
pub fn UnitaryGate::from_kernel(
  name : String,
  dimensions : Array[UInt32],
  kernel : &@kernel.UnitaryKernel,
) -> UnitaryGate raise {
  let shape = @maths.Shape::new(dimensions)
  let size = shape.size()
  if @kernel.LinearKernel::size(kernel) != size {
    raise InvalidGate("kernel dimension or workspace is invalid")
  }
  { label: name, shape, kernel_value: kernel, }
}

///|
/// Constructs a monomial unitary gate from a column permutation and phase factors.
pub fn UnitaryGate::monomial(
  name : String,
  dimensions : Array[UInt32],
  columns : Array[Int32],
  phases : Array[@maths.Complex],
) -> UnitaryGate raise {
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
    kernel_value: @kernel.MonomialKernel::{
      columns: columns.copy(),
      phases: phases.copy(),
    },
  }
}

///|
/// Create a diagonal unitary from one phase per basis state.
pub fn UnitaryGate::diagonal(
  name : String,
  dimensions : Array[UInt32],
  phases : Array[@maths.Complex],
) -> UnitaryGate raise {
  UnitaryGate::monomial(
    name,
    dimensions,
    Array::makei(phases.length(), i => i),
    phases,
  )
}

///|
pub fn UnitaryGate::name(self : UnitaryGate) -> String {
  self.label
}

///|
pub fn UnitaryGate::dim(self : UnitaryGate) -> Array[UInt32] {
  self.shape.to_array()
}

///|
pub fn UnitaryGate::arity(self : UnitaryGate) -> Int32 {
  self.shape.length()
}

///|
pub fn UnitaryGate::size(self : UnitaryGate) -> Int32 {
  self.shape.size()
}

///|
pub fn UnitaryGate::shape(self : UnitaryGate) -> @maths.Shape {
  self.shape
}

///|
pub fn UnitaryGate::kernel(self : UnitaryGate) -> &@kernel.UnitaryKernel {
  self.kernel_value
}

///|
/// Return the inverse unitary using the kernel's adjoint.
pub fn UnitaryGate::adjoint(self : UnitaryGate) -> UnitaryGate {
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
///
/// For example, control values [1, 2] activate the gate when the first two
/// control wires have basis digits 1 and 2, respectively. 
/// The default for each control is its highest basis digit.
pub fn UnitaryGate::controlled(
  self : UnitaryGate,
  control_dimensions~ : Array[UInt32] = [2U],
  control_values? : Array[UInt32],
) -> UnitaryGate raise {
  let shape = control_dimensions.copy()
  for i in 0..<self.shape.length() {
    shape.push(self.shape[i])
  }

  let controlled_shape = @maths.Shape::new(shape)
  let values = control_values.unwrap_or_else(fn() {
    control_dimensions.map(fn(dimension) { dimension - 1U })
  })
  if values.length() != control_dimensions.length() {
    raise InvalidGate("expected one value per control wire")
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
  UnitaryGate::from_kernel("C(" + self.label + ")", shape, @kernel.ControlledKernel::{
    inner: self.kernel_value,
    size: controlled_shape.size(),
    offset: block * self.size(),
  })
}

///|
pub impl Debug for UnitaryGate with fn to_repr(self) {
  Debug::to_repr((self.label, self.shape.to_array()))
}

///|
pub extend UnitaryGate with Debug::{to_repr}

///|
pub impl Gate for UnitaryGate with fn name(self) {
  self.name()
}

///|
pub impl Gate for UnitaryGate with fn shape(self) {
  self.shape()
}

///|
pub impl Gate for UnitaryGate with fn kernel(self) {
  self.kernel()
}

///|
pub impl Gate for UnitaryGate with fn inverse(self) {
  self.adjoint()
}

///|
pub extend UnitaryGate with Gate::{inverse}

///|
fn matrix_kernel(
  data : ArrayView[@maths.Complex],
  size : Int32,
) -> &@kernel.UnitaryKernel {
  let columns = Array::make(size, -1)
  let phases = Array::make(size, @maths.Complex::from_real(0.0))
  for row in 0..<size {
    for col in 0..<size {
      let value = data[row * size + col]
      if value.re != 0.0 || value.im != 0.0 {
        if columns[row] >= 0 {
          return @kernel.DenseKernel::{ data, size, }
        }
        columns[row] = col
        phases[row] = value
      }
    }
    if columns[row] < 0 {
      return @kernel.DenseKernel::{ data, size, }
    }
  }
  @kernel.MonomialKernel::{ columns, phases, }
}
