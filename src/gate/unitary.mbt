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
  let matrix = try! @maths.Matrix::from_array(size, size, matrix)
  match monomial_entries(matrix) {
    Some((columns, phases)) => Monomial(label=name, shape~, columns~, phases~)
    None => Dense(label=name, shape~, matrix~)
  }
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
  Monomial(
    label=name,
    shape~,
    columns=ReadOnlyArray::from_array(columns),
    phases=ReadOnlyArray::from_array(phases),
  )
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
/// Return the conjugate transpose of the gate.
#alias(inverse)
pub fn Gate::adjoint(self : Gate) -> Gate {
  match self {
    Standard(gate) => Standard(gate.inverse())
    Dense(label~, shape~, matrix~) =>
      Dense(label=label + "†", shape~, matrix=matrix.adjoint())
    Monomial(label~, shape~, columns~, phases~) => {
      let inverse = Array::make(columns.length(), 0)
      let conjugates = Array::make(columns.length(), @maths.Complex::zero())
      for row, col in columns {
        inverse[col] = row
        conjugates[col] = phases[row].conj()
      }
      Monomial(
        label=label + "†",
        shape~,
        columns=ReadOnlyArray::from_array(inverse),
        phases=ReadOnlyArray::from_array(conjugates),
      )
    }
    Controlled(label~, shape~, target~, offset~) =>
      Controlled(label=label + "†", shape~, target=target.adjoint(), offset~)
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
pub fn Gate::controlled(
  self : Gate,
  control_dimensions~ : Array[UInt32] = [2U],
  control_values? : Array[UInt32],
) -> Gate raise {
  let target_shape = self.shape()
  let shape = control_dimensions.copy()
  for i in 0..<target_shape.length() {
    shape.push(target_shape[i])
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
  Controlled(
    label="C(" + self.name() + ")",
    shape=controlled_shape,
    target=self,
    offset=block * target_shape.size(),
  )
}
